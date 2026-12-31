/*
 * ps5tpmd.exe (PSWloader v1.3-beta) — Native Windows Software TPM 2.0 Service
 *
 * Hosts Microsoft's official TCG TPM 2.0 reference engine (ms-tpm-20-ref) as a Windows
 * service connected to our CKS-signed kernel CRB provider (\\.\Ps5Tpm / ps5tpm.sys).
 * - Persistent TPM NV state stored in C:\ProgramData\PSWloader\tpm2\NVChip
 * - Automatically provisions a TCG TPM 2.0 EK Credential Profile RSA-2048 X.509 certificate
 *   (EKU 2.23.133.8.1 tCG-kp-EKCertificate) for the TPM's real Endorsement Key in NV index
 *   0x01C00002 on first initialization, so Windows Get-TpmEndorsementKeyInfo succeeds cleanly.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <cfgmgr32.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <direct.h>

#include <openssl/evp.h>
#include <openssl/rsa.h>
#include <openssl/bn.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>
#include <openssl/core_names.h>
#include <openssl/param_build.h>

#define IOCTL_PS5TPM_EXCHANGE CTL_CODE(FILE_DEVICE_UNKNOWN, 0x801, METHOD_BUFFERED, FILE_ANY_ACCESS)
#define CRB_BUF_MAX 0xF80
#define PS5TPM_STATE_DIR "C:\\ProgramData\\PSWloader\\tpm2"
#define PS5TPM_LOG_PATH  "C:\\ProgramData\\PSWloader\\tpm2\\ps5tpmd.log"
#define PS5TPM_LOG_MAX   65536

/* ms-tpm-20-ref platform & TPM entry points */
extern int  _plat__NVEnable(void *platParameter, size_t paramSize);
extern int  _plat__NVNeedsManufacture(void);
extern void _plat__NVDisable(void *platParameter, size_t paramSize);
extern int  _plat__Signal_PowerOn(void);
extern void _plat__Signal_PowerOff(void);
extern void _plat__Signal_Reset(void);
extern void _plat__LocalitySet(unsigned char locality);
extern void _plat__RunCommand(uint32_t requestSize, unsigned char *request,
                              uint32_t *responseSize, unsigned char **response);
extern int  TPM_Manufacture(int firstTime);
extern void _TPM_Init(void);

static volatile LONG gStopService = 0;
static HANDLE gLoopDoneEvt = NULL;
static SERVICE_STATUS_HANDLE gSvcStatusHandle = NULL;
static SERVICE_STATUS gSvcStatus;
static CRITICAL_SECTION gLogLock;
static LONG gLogInit = 0;

static void TpmLog(const char *fmt, ...) {
    if (InterlockedCompareExchange(&gLogInit, 1, 0) == 0) {
        InitializeCriticalSection(&gLogLock);
    }
    EnterCriticalSection(&gLogLock);
    WIN32_FILE_ATTRIBUTE_DATA fad;
    const char *mode = "a";
    if (GetFileAttributesExA(PS5TPM_LOG_PATH, GetFileExInfoStandard, &fad) &&
        fad.nFileSizeHigh == 0 && fad.nFileSizeLow > PS5TPM_LOG_MAX) {
        mode = "w";
    }
    FILE *f = fopen(PS5TPM_LOG_PATH, mode);
    if (f) {
        SYSTEMTIME st;
        GetLocalTime(&st);
        fprintf(f, "[%04u-%02u-%02u %02u:%02u:%02u.%03u] ",
                st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond, st.wMilliseconds);
        va_list ap;
        va_start(ap, fmt);
        vfprintf(f, fmt, ap);
        va_end(ap);
        fputc('\n', f);
        fclose(f);
    }
    LeaveCriticalSection(&gLogLock);
}

static void PutBe16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)(v & 0xFF); }
static void PutBe32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)((v >> 16) & 0xFF);
    p[2] = (uint8_t)((v >> 8) & 0xFF); p[3] = (uint8_t)(v & 0xFF);
}
static uint32_t Be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}
static uint16_t Be16(const uint8_t *p) { return (uint16_t)(((uint16_t)p[0] << 8) | p[1]); }

static uint32_t ExecTpm(const uint8_t *cmd, uint32_t cmdLen, uint8_t *rspOut, uint32_t *rspLenOut) {
    uint8_t tmp[CRB_BUF_MAX];
    uint8_t outTmp[CRB_BUF_MAX];
    if (cmdLen > sizeof(tmp)) return 0xFFFFFFFF;
    memcpy(tmp, cmd, cmdLen);
    uint32_t rLen = sizeof(outTmp);
    unsigned char *rPtr = outTmp;
    _plat__LocalitySet(0);
    _plat__RunCommand(cmdLen, tmp, &rLen, &rPtr);
    if (rspOut && rspLenOut && rPtr && rLen <= CRB_BUF_MAX) {
        memcpy(rspOut, rPtr, rLen);
        *rspLenOut = rLen;
    }
    if (rPtr && rLen >= 10) return Be32(rPtr + 6);
    return 0xFFFFFFFF;
}

/* Provision a TCG-compliant RSA-2048 EK X.509 certificate into NV index 0x01C00002 if absent */
static void ProvisionEkCertificate(void) {
    uint8_t cmd[2048], rsp[CRB_BUF_MAX];
    uint32_t rLen = 0;

    /* 1. Check if NV index 0x01C00002 already exists via TPM2_NV_ReadPublic (0x00000169) */
    PutBe16(cmd + 0, 0x8001); PutBe32(cmd + 2, 14); PutBe32(cmd + 6, 0x00000169);
    PutBe32(cmd + 10, 0x01C00002);
    if (ExecTpm(cmd, 14, rsp, &rLen) == 0) {
        return; /* EK certificate already provisioned in NVChip */
    }

    /* 2. Derive real RSA-2048 EK via TPM2_CreatePrimary (0x00000131) using TCG EK template */
    static const uint8_t ekPubTemplate[] = {
        0x00, 0x01,                   /* TPM_ALG_RSA */
        0x00, 0x0B,                   /* TPM_ALG_SHA256 */
        0x00, 0x03, 0x00, 0xB2,       /* objectAttributes: fixedTPM|fixedParent|sensitiveDataOrigin|adminWithPolicy|restricted|decrypt */
        0x00, 0x20,                   /* authPolicy (32 bytes: TCG EK policyA) */
        0x83, 0x71, 0x97, 0x67, 0x44, 0x84, 0xB3, 0xF8,
        0x1A, 0x90, 0xCC, 0x8D, 0x46, 0xA5, 0xD7, 0x24,
        0xFD, 0x52, 0xD7, 0x6E, 0x06, 0x52, 0x0B, 0x64,
        0xF2, 0xA1, 0xDA, 0x1B, 0x33, 0x14, 0x69, 0xAA,
        /* TPMS_RSA_PARMS: AES-128-CFB symmetric, NULL scheme, 2048-bit, exponent 0 (65537) */
        0x00, 0x06, 0x00, 0x80, 0x00, 0x43,
        0x00, 0x10,
        0x08, 0x00,
        0x00, 0x00, 0x00, 0x00,
        /* unique: 256 zero bytes */
        0x01, 0x00
    };
    uint8_t *p = cmd;
    PutBe16(p, 0x8002); p += 2;       /* TPM_ST_SESSIONS */
    p += 4;                           /* size placeholder */
    PutBe32(p, 0x00000131); p += 4;   /* TPM_CC_CreatePrimary */
    PutBe32(p, 0x4000000B); p += 4;   /* TPM_RH_ENDORSEMENT */
    /* Authorization Area: PWAP empty password (9 bytes) */
    PutBe32(p, 9); p += 4;
    PutBe32(p, 0x40000009); p += 4;   /* TPM_RS_PW */
    PutBe16(p, 0); p += 2;            /* nonce */
    *p++ = 0;                         /* sessionAttributes */
    PutBe16(p, 0); p += 2;            /* hmac */
    /* inSensitive (4 bytes: 0 userAuth, 0 data) */
    PutBe16(p, 4); p += 2; PutBe16(p, 0); p += 2; PutBe16(p, 0); p += 2;
    /* inPublic */
    uint16_t pubLen = (uint16_t)(sizeof(ekPubTemplate) + 256);
    PutBe16(p, pubLen); p += 2;
    memcpy(p, ekPubTemplate, sizeof(ekPubTemplate)); p += sizeof(ekPubTemplate);
    memset(p, 0, 256); p += 256;
    /* outsideInfo (0), creationPCR (0) */
    PutBe16(p, 0); p += 2;
    PutBe32(p, 0); p += 4;
    PutBe32(cmd + 2, (uint32_t)(p - cmd));

    if (ExecTpm(cmd, (uint32_t)(p - cmd), rsp, &rLen) != 0 || rLen < 320) {
        return;
    }
    uint32_t ekHandle = Be32(rsp + 10);
    /* Parse outPublic TPM2B_PUBLIC after 10-byte header + 4-byte handle + 4-byte paramSize */
    uint16_t outPubSize = Be16(rsp + 18);
    if (outPubSize < 260 || (uint32_t)(20 + outPubSize) > rLen) {
        goto flush_ek;
    }
    /* RSA-2048 modulus is the last 256 bytes of outPublic */
    const uint8_t *ekMod = rsp + 20 + outPubSize - 256;

    /* 3. Build TCG-compliant X.509 EK certificate for the real EK public key using OpenSSL 3 */
    EVP_PKEY *ekPubKey = NULL;
    EVP_PKEY *caKey = NULL;
    X509 *cert = NULL;
    BIGNUM *n = BN_bin2bn(ekMod, 256, NULL);
    BIGNUM *e = BN_new();
    if (!n || !e) goto cleanup_ossl;
    BN_set_word(e, 65537);

    OSSL_PARAM_BLD *bld = OSSL_PARAM_BLD_new();
    OSSL_PARAM_BLD_push_BN(bld, OSSL_PKEY_PARAM_RSA_N, n);
    OSSL_PARAM_BLD_push_BN(bld, OSSL_PKEY_PARAM_RSA_E, e);
    OSSL_PARAM *params = OSSL_PARAM_BLD_to_param(bld);
    EVP_PKEY_CTX *pctx = EVP_PKEY_CTX_new_from_name(NULL, "RSA", NULL);
    if (pctx && EVP_PKEY_fromdata_init(pctx) > 0) {
        EVP_PKEY_fromdata(pctx, &ekPubKey, EVP_PKEY_PUBLIC_KEY, params);
    }
    EVP_PKEY_CTX_free(pctx);
    OSSL_PARAM_free(params);
    OSSL_PARAM_BLD_free(bld);
    if (!ekPubKey) goto cleanup_ossl;

    /* Generate ephemeral local PS5 EK CA key to sign the EK cert (no offline PKI private key needed) */
    caKey = EVP_RSA_gen(2048);
    if (!caKey) goto cleanup_ossl;

    cert = X509_new();
    X509_set_version(cert, 2); /* X.509 v3 */
    ASN1_INTEGER_set(X509_get_serialNumber(cert), 0x13602026);
    X509_gmtime_adj(X509_getm_notBefore(cert), -86400L);
    X509_gmtime_adj(X509_getm_notAfter(cert), 31536000L * 20L);
    X509_NAME *name = X509_get_issuer_name(cert);
    X509_NAME_add_entry_by_txt(name, "O", MBSTRING_ASC, (const unsigned char *)"PSWloader Project", -1, -1, 0);
    X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_ASC, (const unsigned char *)"PS5 Software TPM 2.0 EK CA", -1, -1, 0);
    X509_set_pubkey(cert, ekPubKey);

    X509V3_CTX v3ctx;
    X509V3_set_ctx_nodb(&v3ctx);
    X509V3_set_ctx(&v3ctx, cert, cert, NULL, NULL, 0);
    X509_EXTENSION *ex;
    if ((ex = X509V3_EXT_conf_nid(NULL, &v3ctx, NID_basic_constraints, "critical,CA:FALSE"))) {
        X509_add_ext(cert, ex, -1); X509_EXTENSION_free(ex);
    }
    if ((ex = X509V3_EXT_conf_nid(NULL, &v3ctx, NID_key_usage, "critical,keyEncipherment"))) {
        X509_add_ext(cert, ex, -1); X509_EXTENSION_free(ex);
    }
    if ((ex = X509V3_EXT_conf_nid(NULL, &v3ctx, NID_ext_key_usage, "2.23.133.8.1"))) {
        X509_add_ext(cert, ex, -1); X509_EXTENSION_free(ex);
    }

    if (X509_sign(cert, caKey, EVP_sha256()) <= 0) goto cleanup_ossl;

    int derLen = i2d_X509(cert, NULL);
    if (derLen > 0 && derLen <= 1536) {
        uint8_t der[1536];
        uint8_t *dp = der;
        i2d_X509(cert, &dp);

        /* 4. TPM2_NV_DefineSpace (0x0000012A) for 0x01C00002 (Platform Hierarchy) */
        p = cmd;
        PutBe16(p, 0x8002); p += 2; p += 4;
        PutBe32(p, 0x0000012A); p += 4;
        PutBe32(p, 0x4000000C); p += 4; /* TPM_RH_PLATFORM */
        PutBe32(p, 9); p += 4; PutBe32(p, 0x40000009); p += 4; PutBe16(p, 0); p += 2; *p++ = 0; PutBe16(p, 0); p += 2;
        PutBe16(p, 0); p += 2;          /* auth (empty) */
        /* publicInfo TPM2B_NV_PUBLIC (14 bytes) */
        PutBe16(p, 14); p += 2;
        PutBe32(p, 0x01C00002); p += 4; /* nvIndex */
        PutBe16(p, 0x000B); p += 2;     /* SHA256 */
        /* TPMA_NV_PLATFORMCREATE|NO_DA|AUTHREAD|OWNERREAD|PPREAD|PPWRITE (required for TPM_RH_PLATFORM) */
        PutBe32(p, 0x42070001); p += 4;
        PutBe16(p, 0); p += 2;          /* authPolicy (0) */
        PutBe16(p, (uint16_t)derLen); p += 2;
        PutBe32(cmd + 2, (uint32_t)(p - cmd));
        uint32_t defRc = ExecTpm(cmd, (uint32_t)(p - cmd), rsp, &rLen);
        TpmLog("EK cert NV_DefineSpace(0x01C00002, %d B) rc=0x%08X", derLen, defRc);
        if (defRc == 0) {
            /* 5. Write EK cert in 512-byte chunks via TPM2_NV_Write (0x00000137) */
            for (int off = 0; off < derLen; off += 512) {
                int chunk = (derLen - off > 512) ? 512 : (derLen - off);
                p = cmd;
                PutBe16(p, 0x8002); p += 2; p += 4;
                PutBe32(p, 0x00000137); p += 4;
                PutBe32(p, 0x4000000C); p += 4; /* authHandle = PLATFORM */
                PutBe32(p, 0x01C00002); p += 4; /* nvIndex */
                PutBe32(p, 9); p += 4; PutBe32(p, 0x40000009); p += 4; PutBe16(p, 0); p += 2; *p++ = 0; PutBe16(p, 0); p += 2;
                PutBe16(p, (uint16_t)chunk); p += 2;
                memcpy(p, der + off, chunk); p += chunk;
                PutBe16(p, (uint16_t)off); p += 2;
                PutBe32(cmd + 2, (uint32_t)(p - cmd));
                uint32_t wrRc = ExecTpm(cmd, (uint32_t)(p - cmd), rsp, &rLen);
                if (wrRc != 0) {
                    TpmLog("EK cert NV_Write(off=%d, len=%d) rc=0x%08X", off, chunk, wrRc);
                }
            }
        }
    }

cleanup_ossl:
    X509_free(cert);
    EVP_PKEY_free(caKey);
    EVP_PKEY_free(ekPubKey);
    BN_free(n);
    BN_free(e);
flush_ek:
    /* Flush transient EK handle */
    PutBe16(cmd + 0, 0x8001); PutBe32(cmd + 2, 14); PutBe32(cmd + 6, 0x00000165); PutBe32(cmd + 10, ekHandle);
    ExecTpm(cmd, 14, rsp, &rLen);
}

static int InitTpmEngine(void) {
    CreateDirectoryA("C:\\ProgramData\\PSWloader", NULL);
    CreateDirectoryA(PS5TPM_STATE_DIR, NULL);
    _chdir(PS5TPM_STATE_DIR);

    int nvEn = _plat__NVEnable(NULL, 0);
    int needsMfg = _plat__NVNeedsManufacture();
    TpmLog("InitTpmEngine: NVEnable=%d needsManufacture=%d", nvEn, needsMfg);
    if (needsMfg) {
        int manuf = TPM_Manufacture(1); /* 0=OK, 1=ALREADY_DONE */
        TpmLog("TPM_Manufacture(1) -> %d", manuf);
        if (manuf != 0 && manuf != 1) {
            manuf = TPM_Manufacture(0);
            TpmLog("TPM_Manufacture(0) -> %d", manuf);
        }
    }
    _plat__Signal_PowerOn();
    _TPM_Init();

    /* Run initial TPM2_Startup(CLEAR) + SelfTest(YES) so TPM is immediately operational;
     * if existing NVChip failed integrity/startup, back it up before any re-manufacture. */
    uint8_t su[12] = { 0x80, 0x01, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x01, 0x44, 0x00, 0x00 };
    uint8_t st[11] = { 0x80, 0x01, 0x00, 0x00, 0x00, 0x0B, 0x00, 0x00, 0x01, 0x43, 0x01 };
    uint8_t rsp[CRB_BUF_MAX]; uint32_t rLen = 0;
    uint32_t suRc = ExecTpm(su, sizeof(su), rsp, &rLen);
    TpmLog("TPM2_Startup(CLEAR) #1 rc=0x%08X", suRc);
    if (suRc != 0 && suRc != 0x00000100u) {
        /* First retry non-destructively after reset before regenerating seeds via TPM_Manufacture */
        _plat__Signal_PowerOn();
        _TPM_Init();
        suRc = ExecTpm(su, sizeof(su), rsp, &rLen);
        TpmLog("TPM2_Startup(CLEAR) #2 rc=0x%08X", suRc);
    }
    if (suRc != 0 && suRc != 0x00000100u) {
        WIN32_FILE_ATTRIBUTE_DATA fad;
        if (GetFileAttributesExA("NVChip", GetFileExInfoStandard, &fad) &&
            (fad.nFileSizeHigh > 0 || fad.nFileSizeLow > 0)) {
            BOOL bakOk = CopyFileA("NVChip", "NVChip.bak", FALSE);
            TpmLog("CRITICAL: backing up NVChip -> NVChip.bak ok=%d before fallback TPM_Manufacture (suRc=0x%08X)", bakOk, suRc);
        }
        int manuf = TPM_Manufacture(1);
        if (manuf != 0 && manuf != 1) manuf = TPM_Manufacture(0);
        TpmLog("Fallback TPM_Manufacture -> %d", manuf);
        _plat__Signal_PowerOn();
        _TPM_Init();
        suRc = ExecTpm(su, sizeof(su), rsp, &rLen);
        TpmLog("TPM2_Startup(CLEAR) #3 rc=0x%08X", suRc);
    }
    uint32_t stRc = ExecTpm(st, sizeof(st), rsp, &rLen);
    TpmLog("TPM2_SelfTest(YES) rc=0x%08X", stRc);
    ProvisionEkCertificate();
    return 0;
}

static DWORD WINAPI KickTpmDeviceThread(LPVOID lpParam) {
    (void)lpParam;
    /* Immediately check ACPI\MSFT0101 via native CfgMgr32 (no PowerShell/1500ms sleep) */
    ULONG listLen = 0;
    CONFIGRET cr = CM_Get_Device_ID_List_SizeA(&listLen, "ACPI\\MSFT0101", CM_GETIDLIST_FILTER_ENUMERATOR);
    if (cr != CR_SUCCESS || listLen <= 1) {
        cr = CM_Get_Device_ID_List_SizeA(&listLen, NULL, CM_GETIDLIST_FILTER_PRESENT);
        if (cr != CR_SUCCESS || listLen <= 1) {
            TpmLog("CfgMgr32: no device list (cr=0x%X)", cr);
            return 0;
        }
        char *buf = (char *)malloc(listLen);
        if (!buf) return 0;
        if (CM_Get_Device_ID_ListA(NULL, buf, listLen, CM_GETIDLIST_FILTER_PRESENT) == CR_SUCCESS) {
            for (const char *id = buf; *id; id += strlen(id) + 1) {
                if (strstr(id, "MSFT0101") == NULL) continue;
                DEVINST dn = 0;
                if (CM_Locate_DevNodeA(&dn, (DEVINSTID_A)id, CM_LOCATE_DEVNODE_NORMAL) == CR_SUCCESS) {
                    ULONG st = 0, prob = 0;
                    if (CM_Get_DevNode_Status(&st, &prob, dn, 0) == CR_SUCCESS) {
                        TpmLog("DevNode %s status=0x%08X prob=%lu", id, st, prob);
                        if ((st & DN_HAS_PROBLEM) || !(st & DN_STARTED)) {
                            CONFIGRET d1 = CM_Disable_DevNode(dn, 0);
                            Sleep(100);
                            CONFIGRET d2 = CM_Enable_DevNode(dn, 0);
                            TpmLog("Restarted %s via CfgMgr32 disable=0x%X enable=0x%X", id, d1, d2);
                        }
                    }
                }
            }
        }
        free(buf);
        return 0;
    }
    char *buf = (char *)malloc(listLen);
    if (!buf) return 0;
    if (CM_Get_Device_ID_ListA("ACPI\\MSFT0101", buf, listLen, CM_GETIDLIST_FILTER_ENUMERATOR) == CR_SUCCESS) {
        for (const char *id = buf; *id; id += strlen(id) + 1) {
            DEVINST dn = 0;
            if (CM_Locate_DevNodeA(&dn, (DEVINSTID_A)id, CM_LOCATE_DEVNODE_NORMAL) == CR_SUCCESS) {
                ULONG st = 0, prob = 0;
                if (CM_Get_DevNode_Status(&st, &prob, dn, 0) == CR_SUCCESS) {
                    TpmLog("DevNode %s status=0x%08X prob=%lu", id, st, prob);
                    if ((st & DN_HAS_PROBLEM) || !(st & DN_STARTED)) {
                        CONFIGRET d1 = CM_Disable_DevNode(dn, 0);
                        Sleep(100);
                        CONFIGRET d2 = CM_Enable_DevNode(dn, 0);
                        TpmLog("Restarted %s via CfgMgr32 disable=0x%X enable=0x%X", id, d1, d2);
                    }
                }
            }
        }
    }
    free(buf);
    return 0;
}

static void EnsureKernelDriverRunning(void) {
    SC_HANDLE scm = OpenSCManagerA(NULL, NULL, SC_MANAGER_CONNECT);
    if (!scm) return;
    SC_HANDLE svc = OpenServiceA(scm, "ps5tpm", SERVICE_START);
    if (svc) {
        StartServiceA(svc, 0, NULL);
        CloseServiceHandle(svc);
    }
    CloseServiceHandle(scm);
}

static void RunBridgeLoop(void) {
    InitTpmEngine();
    EnsureKernelDriverRunning();

    HANDLE hDev = INVALID_HANDLE_VALUE;
    int kicked = 0;
    while (!InterlockedCompareExchange(&gStopService, 0, 0)) {
        if (hDev == INVALID_HANDLE_VALUE) {
            hDev = CreateFileA("\\\\.\\Ps5Tpm", GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
            if (hDev == INVALID_HANDLE_VALUE) {
                EnsureKernelDriverRunning();
                Sleep(500);
                continue;
            }
            if (!kicked) {
                kicked = 1;
                HANDLE ht = CreateThread(NULL, 0, KickTpmDeviceThread, NULL, 0, NULL);
                if (ht) CloseHandle(ht);
            }
        }

        uint8_t cmdBuf[CRB_BUF_MAX];
        uint8_t rspBuf[CRB_BUF_MAX];
        DWORD rspLen = 0;
        DWORD cmdLen = 0;

        while (!InterlockedCompareExchange(&gStopService, 0, 0)) {
            cmdLen = 0;
            BOOL ok = DeviceIoControl(hDev, IOCTL_PS5TPM_EXCHANGE,
                                      rspLen ? rspBuf : NULL, rspLen,
                                      cmdBuf, sizeof(cmdBuf), &cmdLen, NULL);
            rspLen = 0;
            if (!ok) {
                CloseHandle(hDev);
                hDev = INVALID_HANDLE_VALUE;
                Sleep(500);
                break;
            }
            if (cmdLen >= 10) {
                uint8_t outTmp[CRB_BUF_MAX];
                uint32_t outSz = sizeof(outTmp);
                unsigned char *outPtr = outTmp;
                _plat__LocalitySet(0);
                _plat__RunCommand(cmdLen, cmdBuf, &outSz, &outPtr);
                if (outPtr && outSz >= 10 && outSz <= sizeof(rspBuf)) {
                    memcpy(rspBuf, outPtr, outSz);
                    rspLen = outSz;
                } else {
                    PutBe16(rspBuf, 0x8001); PutBe32(rspBuf + 2, 10); PutBe32(rspBuf + 6, 0x00000100);
                    rspLen = 10;
                }
            }
        }
    }

    if (hDev != INVALID_HANDLE_VALUE) CloseHandle(hDev);
    /* Commit orderly TPM state to NVChip on service stop/shutdown if not already shut down */
    {
        uint8_t sd[12] = { 0x80, 0x01, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x01, 0x45, 0x00, 0x00 };
        uint32_t sdRc = ExecTpm(sd, sizeof(sd), NULL, NULL);
        TpmLog("Shutdown: TPM2_Shutdown(CLEAR) rc=0x%08X", sdRc);
    }
    _plat__Signal_PowerOff();
    _plat__NVDisable(NULL, 0);
    TpmLog("Shutdown complete (NV committed & closed)");
    if (gLoopDoneEvt) SetEvent(gLoopDoneEvt);
}

static VOID WINAPI SvcCtrlHandler(DWORD ctrl) {
    if (ctrl == SERVICE_CONTROL_STOP || ctrl == SERVICE_CONTROL_SHUTDOWN) {
        TpmLog("SvcCtrlHandler ctrl=%lu", ctrl);
        gSvcStatus.dwCurrentState = SERVICE_STOP_PENDING;
        gSvcStatus.dwWaitHint = 5000;
        gSvcStatus.dwCheckPoint = 1;
        SetServiceStatus(gSvcStatusHandle, &gSvcStatus);
        InterlockedExchange(&gStopService, 1);
    }
}

static VOID WINAPI SvcMain(DWORD argc, LPSTR *argv) {
    (void)argc; (void)argv;
    SetProcessShutdownParameters(0x100, 0); /* stop after KeyIso / NgcSvc */
    gLoopDoneEvt = CreateEventA(NULL, TRUE, FALSE, NULL);
    gSvcStatusHandle = RegisterServiceCtrlHandlerA("Ps5TpmService", SvcCtrlHandler);
    if (!gSvcStatusHandle) return;
    memset(&gSvcStatus, 0, sizeof(gSvcStatus));
    gSvcStatus.dwServiceType = SERVICE_WIN32_OWN_PROCESS;
    gSvcStatus.dwCurrentState = SERVICE_RUNNING;
    gSvcStatus.dwControlsAccepted = SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN;
    SetServiceStatus(gSvcStatusHandle, &gSvcStatus);

    RunBridgeLoop();
    if (gLoopDoneEvt) {
        WaitForSingleObject(gLoopDoneEvt, 5000);
        CloseHandle(gLoopDoneEvt);
        gLoopDoneEvt = NULL;
    }

    gSvcStatus.dwCurrentState = SERVICE_STOPPED;
    gSvcStatus.dwWaitHint = 0;
    gSvcStatus.dwCheckPoint = 0;
    SetServiceStatus(gSvcStatusHandle, &gSvcStatus);
}

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "--console") == 0) {
        RunBridgeLoop();
        return 0;
    }
    SERVICE_TABLE_ENTRYA tbl[] = {
        { (LPSTR)"Ps5TpmService", SvcMain },
        { NULL, NULL }
    };
    if (!StartServiceCtrlDispatcherA(tbl)) {
        RunBridgeLoop();
    }
    return 0;
}
