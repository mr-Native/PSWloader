/* pswui_i18n.h - Localization & vector flags for PSWloader WinPE Dashboard (EN / DE / ES / FR / zh-CN) */
#ifndef PSWUI_I18N_H
#define PSWUI_I18N_H

#include <windows.h>
#include <wchar.h>
#include <stdio.h>

typedef enum {
    LANG_EN = 0,
    LANG_DE = 1,
    LANG_ES = 2,
    LANG_FR = 3,
    LANG_ZH = 4,
    LANG_COUNT = 5
} PswLang;

static PswLang gLang = LANG_EN;
static int gHasCjkGlyphs = -1;

static const wchar_t * const kLangCodes[LANG_COUNT]  = { L"en", L"de", L"es", L"fr", L"zh-CN" };
static const wchar_t * const kLangBadges[LANG_COUNT] = { L"EN", L"DE", L"ES", L"FR", L"ZH" };
static const wchar_t * const kLangNames[LANG_COUNT]  = {
    L"English",
    L"Deutsch",
    L"Espa\x00F1ol",
    L"Fran\x00E7" L"ais",
    L"\x7B80\x4F53\x4E2D\x6587"
};

typedef enum {
    STR_TAB_OVERVIEW = 0,
    STR_TAB_HW,
    STR_TAB_HEALTH,
    STR_TAB_MON,
    STR_TAB_TOOLS,
    STR_CHOOSE_LANG,
    STR_CONTINUE,
    STR_LANG_HINT,
    STR_LANG_KEYS,
    STR_CHECKING_HEAD,
    STR_CHECKING_SUB,
    STR_RESTART_HEAD,
    STR_RESTART_SUB1,
    STR_RESTART_SUB2,
    STR_PREP_CARD,
    STR_DRIVES_CARD,
    STR_NO_DRIVES,
    STR_ROLE_INSTALL,
    STR_ROLE_TARGET,
    STR_ROLE_OTHER,
    STR_INSTALL_HEAD,
    STR_INSTALL_SUB_OK,
    STR_INSTALL_SUB_WARN,
    STR_COMPACT_BTN,
    STR_EXPAND_BTN,
    STR_SIDE_OK,
    STR_SIDE_NOTE,
    STR_SIDE_PROB,
    STR_FACT_CONSOLE,
    STR_FACT_PSWLOADER,
    STR_FACT_SETUP,
    STR_FACT_FW,
    STR_FACT_XHCI,
    STR_FACT_RAM,
    STR_STORAGE_CAP,
    STR_HW_CAP,
    STR_HEALTH_SUB_READY,
    STR_HEALTH_SUB_WARN,
    STR_NEEDS_ATT,
    STR_GRP_SYSBOOT,
    STR_GRP_STORAGE,
    STR_TOOLS_ZIP_TITLE,
    STR_TOOLS_ZIP_DESC,
    STR_TOOLS_LANG_TITLE,
    STR_TOOLS_LANG_DESC,
    STR_ZIP_BTN_SHORT,
    STR_LBL_CPU,
    STR_LBL_GPU,
    STR_LBL_USBM2,
    STR_LBL_NET,
    STR_LBL_SECURITY,
    STR_STATUS_READY,
    STR_STATUS_PREP,
    STR_STATUS_INST,
    STR_SUB_SETUP,
    STR_SUB_FREE,
    STR_PHASE_COPY,
    STR_PHASE_FINAL,
    STR_ZIP_CREATE,
    STR_ZIP_WORKING,
    STR_ZIP_OPEN_MON,
    STR_CHK_FW,
    STR_CHK_DRV,
    STR_CHK_XHCI,
    STR_CHK_INST_DRV,
    STR_CHK_TGT_DRV,
    STR_CHK_CKS,
    STR_CHK_MON_ACT,
    STR_MON_CARD,
    STR_MON_LOG_CARD,
    STR_MON_WAIT_HEAD,
    STR_MON_WAIT_SUB,
    STR_MON_ACTIVE,
    STR_MON_FINAL,
    STR_MON_SLOW,
    STR_MON_STALL,
    STR_MON_WRITTEN,
    STR_MON_SPEED,
    STR_MON_PHASE,
    STR_MON_ELAPSED,
    STR_MON_GRAPH_CAP,
    STR_FOOT_WAIT,
    STR_FOOT_READY,
    STR_FOOT_WARN,
    STR_FOOT_INSTALL,
    STR_STEP_LOAD_DRV,
    STR_STEP_USB_PREP,
    STR_STEP_SCAN_DISKS,
    STR_STEP_READY,
    STR_WARN_HOME_IGNORED,
    STR_WARN_UNSUP_ONLY,
    STR_WARN_NO_TARGET,
    STR_VAL_PENDING,
    STR_VAL_NOT_CONN,
    STR_VAL_CHECK_MSI,
    STR_VAL_MISSING,
    STR_VAL_NO_DRIVE,
    STR_LBL_FIRMWARE,
    STR_MON_WAIT_LOG,
    STR_MON_GRAPH_AXIS,
    STR_MON_LOG_START,
    STR_MON_LOG_FINAL,
    STR_MON_LOG_STALL,
    STR_MON_LOG_PROG,
    STR_ZIP_ERR,
    STR_ZIP_THREAD_ERR,
    STR_COMPAT_HEAD,
    STR_COMPAT_SUB,
    STR_COMPAT_REASON_OLD,
    STR_COMPAT_REASON_ED,
    STR_COMPAT_REASON_CIP,
    STR_COMPAT_BODY,
    STR_COMPAT_CONTINUE,
    STR_COMPAT_CANCEL,
    STR_COMPAT_KEYS,
    STR_SHUTDOWN_HEAD,
    STR_SHUTDOWN_SUB,
    STR_TOOLS_CKS_TITLE,
    STR_TOOLS_CKS_DESC,
    STR_TOOLS_CKS_BTN,
    STR_TOOLS_CKS_RUNNING,
    STR_TOOLS_CKS_OK,
    STR_TOOLS_CKS_FAIL,
    STR_TOOLS_BOT_TITLE,
    STR_TOOLS_BOT_DESC,
    STR_TOOLS_BOT_BTN,
    STR_TOOLS_BOT_RUNNING,
    STR_TOOLS_BOT_OK_BOT,
    STR_TOOLS_BOT_OK_UASP,
    STR_TOOLS_BOT_FAIL,
    STR_COUNT
} PswStrId;

static const wchar_t * const kStr[STR_COUNT][LANG_COUNT] = {
    [STR_TAB_OVERVIEW] = { L"Overview", L"\x00DC" L"bersicht", L"Resumen", L"Aper\x00E7u", L"\x6982\x89C8" },
    [STR_TAB_HW]       = { L"Hardware", L"Hardware", L"Hardware", L"Mat\x00E9riel", L"\x786C\x4EF6" },
    [STR_TAB_HEALTH]   = { L"Health", L"Status", L"Estado", L"Sant\x00E9", L"\x5065\x5EB7" },
    [STR_TAB_MON]      = { L"Monitor", L"Monitor", L"Monitor", L"Moniteur", L"\x76D1\x63A7" },
    [STR_TAB_TOOLS]    = { L"Tools", L"Optionen", L"Herramientas", L"Outils", L"\x5DE5\x5177" },
    [STR_CHOOSE_LANG] = {
        L"Choose your language",
        L"Sprache w\x00E4hlen",
        L"Elige tu idioma",
        L"Choisissez votre langue",
        L"\x9009\x62E9\x8BED\x8A00"
    },
    [STR_CONTINUE] = {
        L"Continue",
        L"Weiter",
        L"Continuar",
        L"Continuer",
        L"\x7EE7\x7EED"
    },
    [STR_LANG_HINT] = {
        L"Applies to Setup & Dashboard (changeable in Tools).",
        L"Gilt f\x00FCr Setup & Dashboard (in Optionen \x00E4nderbar).",
        L"Para instalador y Panel (cambiable en Herramientas).",
        L"Pour l'installeur et le Dashboard (modifiable dans Outils).",
        L"\x9002\x7528\x4E8E\x5B89\x88C5\x4E0E\x9762\x677F\xFF08\x53EF\x968F\x65F6\x66F4\x6539\xFF09\x3002"
    },
    [STR_LANG_KEYS] = {
        L"\x2190/\x2192 Select  \x00B7  Enter Continue",
        L"\x2190/\x2192 Ausw\x00E4hlen  \x00B7  Enter Weiter",
        L"\x2190/\x2192 Elegir  \x00B7  Enter Continuar",
        L"\x2190/\x2192 Choisir  \x00B7  Entr\x00E9" L"e Continuer",
        L"\x2190/\x2192 \x9009\x62E9  \x00B7  Enter \x7EE7\x7EED"
    },

    [STR_CHECKING_HEAD] = {
        L"Checking the system ...",
        L"System wird gepr\x00FC" L"ft ...",
        L"Comprobando el sistema ...",
        L"V\x00E9rification du syst\x00E8me ...",
        L"\x6B63\x5728\x68C0\x67E5\x7CFB\x7EDF ..."
    },
    [STR_CHECKING_SUB] = {
        L"Preparing PS5 drivers, USB ports and drives ...",
        L"PS5-Treiber, USB-Ports & Laufwerke werden vorbereitet ...",
        L"Preparando controladores PS5, USB y discos ...",
        L"Pr\x00E9paration des pilotes PS5, USB et disques ...",
        L"\x6B63\x5728\x51C6\x5907 PS5 \x9A71\x52A8\x3001USB \x7AEF\x53E3\x4E0E\x78C1\x76D8 ..."
    },
    [STR_RESTART_HEAD] = {
        L"Restart needed for drive detection",
        L"Neustart f\x00FCr Laufwerkserkennung",
        L"Reinicio para detectar unidades",
        L"Red\x00E9marrage requis pour les disques",
        L"\x9700\x91CD\x542F\x4EE5\x8BC6\x522B\x78C1\x76D8"
    },
    [STR_RESTART_SUB1] = {
        L"Restarting once so Windows Setup loads PS5 drivers",
        L"Neustart zum Laden der PS5-Treiber",
        L"Reiniciando para cargar controladores PS5",
        L"Red\x00E9marrage pour charger les pilotes PS5",
        L"\x6B63\x5728\x91CD\x542F\x4EE5\x52A0\x8F7D PS5 \x9A71\x52A8"
    },
    [STR_RESTART_SUB2] = {
        L"and lists all connected drives.",
        L"und Erkennen aller Laufwerke.",
        L"y detectar las unidades conectadas.",
        L"et d\x00E9tecter tous les disques.",
        L"\x5E76\x8BC6\x522B\x6240\x6709\x78C1\x76D8\x3002"
    },
    [STR_PREP_CARD] = {
        L"DRIVER & SETUP PREPARATION",
        L"TREIBER & SETUP-VORBEREITUNG",
        L"PREPARACI\x00D3N DE CONTROLADORES",
        L"PR\x00C9PARATION DES PILOTES",
        L"\x9A71\x52A8\x4E0E\x5B89\x88C5\x51C6\x5907"
    },
    [STR_DRIVES_CARD] = {
        L"DETECTED DRIVES & PORT SPEED",
        L"ERKANNTE LAUFWERKE & PORT-GESCHWINDIGKEIT",
        L"UNIDADES DETECTADAS Y VELOCIDAD DE PUERTO",
        L"DISQUES D\x00C9TECT\x00C9S & VITESSE DE PORT",
        L"\x5DF2\x68C0\x6D4B\x78C1\x76D8\x4E0E\x7AEF\x53E3\x901F\x5EA6"
    },
    [STR_NO_DRIVES] = {
        L"Drive scan pending or no drives detected yet.",
        L"Laufwerkspr\x00FC" L"fung l\x00E4uft noch oder kein Laufwerk erkannt.",
        L"Escaneo pendiente o sin unidades detectadas.",
        L"Analyse en cours ou aucun disque d\x00E9tect\x00E9.",
        L"\x6B63\x5728\x626B\x63CF\x78C1\x76D8\x6216\x672A\x68C0\x6D4B\x5230\x78C1\x76D8\x3002"
    },
    [STR_ROLE_INSTALL] = { L"Install", L"Install", L"Instalador", L"Install.", L"\x5B89\x88C5\x76D8" },
    [STR_ROLE_TARGET]  = { L"Target",  L"Ziel",    L"Destino",    L"Cible",    L"\x76EE\x6807\x76D8" },
    [STR_ROLE_OTHER]   = { L"Disk",    L"Laufwerk",L"Disco",      L"Disque",   L"\x78C1\x76D8" },
    [STR_INSTALL_HEAD] = {
        L"Windows is being installed",
        L"Windows wird installiert",
        L"Windows se est\x00E1 instalando",
        L"Windows est en cours d'installation",
        L"\x6B63\x5728\x5B89\x88C5 Windows"
    },
    [STR_INSTALL_SUB_OK] = {
        L"PS5 drivers ready — live copy active.",
        L"PS5-Treiber bereit — Kopier-Monitor aktiv.",
        L"Controladores PS5 listos — copia en curso.",
        L"Pilotes PS5 pr\x00EAts — copie en cours.",
        L"PS5 \x9A71\x52A8\x5C31\x7EEA \x2014 \x6B63\x5728\x5B9E\x65F6\x590D\x5236\x3002"
    },
    [STR_INSTALL_SUB_WARN] = {
        L"Ready with notes — see Health tab.",
        L"Mit Hinweisen bereit — siehe Status.",
        L"Listo con avisos — revisa Estado.",
        L"Pr\x00EAt avec remarques — voir Sant\x00E9.",
        L"\x5DF2\x5C31\x7EEA\xFF08\x6709\x63D0\x793A\xFF09\x2014 \x8BF7\x67E5\x770B\x5065\x5EB7\x9875\x3002"
    },
    [STR_COMPACT_BTN] = { L"Compact view", L"Kompaktansicht", L"Vista compacta", L"Vue compacte", L"\x7CBE\x7B80\x89C6\x56FE" },
    [STR_EXPAND_BTN]  = { L"Open Dashboard", L"Dashboard \x00F6" L"ffnen", L"Abrir Panel", L"Ouvrir Panel", L"\x5C55\x5F00\x9762\x677F" },
    [STR_SIDE_OK]     = { L"No problems", L"Keine Probleme", L"Sin problemas", L"Aucun probl\x00E8me", L"\x65E0\x95EE\x9898" },
    [STR_SIDE_NOTE]   = { L"Notes found", L"Hinweise aktiv", L"Avisos activos", L"Remarques actives", L"\x5B58\x5728\x63D0\x793A" },
    [STR_SIDE_PROB]   = { L"Problem found", L"Problem erkannt", L"Problema detectado", L"Probl\x00E8me d\x00E9tect\x00E9", L"\x53D1\x73B0\x95EE\x9898" },
    [STR_FACT_CONSOLE]   = { L"CONSOLE", L"KONSOLE", L"CONSOLA", L"CONSOLE", L"\x4E3B\x673A" },
    [STR_FACT_PSWLOADER] = { L"PSWLOADER", L"PSWLOADER", L"PSWLOADER", L"PSWLOADER", L"PSWLOADER" },
    [STR_FACT_SETUP]     = { L"SETUP", L"SETUP", L"INSTALADOR", L"INSTALLATION", L"\x5B89\x88C5" },
    [STR_FACT_FW]        = { L"FIRMWARE", L"FIRMWARE", L"FIRMWARE", L"FIRMWARE", L"\x56FA\x4EF6" },
    [STR_FACT_XHCI]      = { L"USB XHCI", L"USB XHCI", L"USB XHCI", L"USB XHCI", L"USB XHCI" },
    [STR_FACT_RAM]       = { L"MEMORY", L"ARBEITSSPEICHER", L"MEMORIA", L"M\x00C9MOIRE", L"\x5185\x5B58" },
    [STR_STORAGE_CAP]    = { L"STORAGE", L"SPEICHER", L"ALMACENAMIENTO", L"STOCKAGE", L"\x5B58\x50A8" },
    [STR_HW_CAP]         = { L"HARDWARE", L"HARDWARE", L"HARDWARE", L"MAT\x00C9RIEL", L"\x786C\x4EF6" },
    [STR_HEALTH_SUB_READY] = { L"Drivers, USB ports and firmware ready.", L"Treiber, Ports & Firmware bereit.", L"Controladores, puertos y firmware listos.", L"Pilotes, ports et firmware pr\x00EAts.", L"\x9A71\x52A8\x3001\x7AEF\x53E3\x4E0E\x56FA\x4EF6\x5C31\x7EEA\x3002" },
    [STR_HEALTH_SUB_WARN]  = { L"Check highlighted notes below.", L"Hinweise unten pr\x00FC" L"fen.", L"Revisa los avisos abajo.", L"V\x00E9rifiez les remarques ci-dessous.", L"\x8BF7\x68C0\x67E5\x4E0B\x65B9\x63D0\x793A\x3002" },
    [STR_NEEDS_ATT]        = { L"NEEDS ATTENTION", L"ACHTUNG ERFORDERLICH", L"REQUIERE ATENCI\x00D3N", L"ATTENTION REQUISE", L"\x9700\x8981\x5173\x6CE8" },
    [STR_GRP_SYSBOOT]      = { L"SYSTEM", L"SYSTEM", L"SISTEMA", L"SYST\x00C8ME", L"\x7CFB\x7EDF" },
    [STR_GRP_STORAGE]      = { L"STORAGE", L"LAUFWERKE", L"DISCOS", L"STOCKAGE", L"\x5B58\x50A8" },
    [STR_TOOLS_ZIP_TITLE]  = { L"Support zip", L"Support-ZIP", L"ZIP de soporte", L"ZIP de support", L"\x652F\x6301 ZIP" },
    [STR_TOOLS_ZIP_DESC]   = { L"Save logs and drive diagnostics as a zip.", L"Logs & Laufwerksdaten als ZIP speichern.", L"Guarda registros y datos en un zip.", L"Enregistre journaux et diagnostics en zip.", L"\x5C06\x65E5\x5FD7\x4E0E\x78C1\x76D8\x8BCA\x65AD\x4FDD\x5B58\x4E3A ZIP\x3002" },
    [STR_TOOLS_LANG_TITLE] = { L"Language", L"Sprache", L"Idioma", L"Langue", L"\x8BED\x8A00" },
    [STR_TOOLS_LANG_DESC]  = { L"Language for Setup and Dashboard.", L"Sprache f\x00FCr Setup & Dashboard.", L"Idioma para Setup y Panel.", L"Langue du Setup et Dashboard.", L"\x5B89\x88C5\x4E0E\x9762\x677F\x8BED\x8A00\x3002" },
    [STR_ZIP_BTN_SHORT]    = { L"Create zip", L"ZIP erstellen", L"Crear ZIP", L"Cr\x00E9" L"er le ZIP", L"\x521B\x5EFA ZIP" },
    [STR_LBL_CPU]          = { L"Processor", L"Prozessor", L"Procesador", L"Processeur", L"\x5904\x7406\x5668" },
    [STR_LBL_GPU]          = { L"Graphics", L"Grafikkarte", L"Gr\x00E1" L"ficos", L"Carte graphique", L"\x663E\x5361" },
    [STR_LBL_USBM2]        = { L"USB / M.2", L"USB / M.2", L"USB / M.2", L"USB / M.2", L"USB / M.2" },
    [STR_LBL_NET]          = { L"Network", L"Netzwerk", L"Red", L"R\x00E9" L"seau", L"\x7F51\x7EDC" },
    [STR_LBL_SECURITY]     = { L"Security", L"Sicherheit", L"Seguridad", L"S\x00E9" L"curit\x00E9", L"\x5B89\x5168" },
    [STR_STATUS_READY]     = { L"Ready", L"Bereit", L"Listo", L"Pr\x00EAt", L"\x5C31\x7EEA" },
    [STR_STATUS_PREP]      = { L"Preparing", L"Vorbereitung", L"Preparando", L"Pr\x00E9paration", L"\x51C6\x5907\x4E2D" },
    [STR_STATUS_INST]      = { L"Installing", L"Installiert", L"Instalando", L"Installation", L"\x5B89\x88C5\x4E2D" },
    [STR_SUB_SETUP]        = { L"Windows 11 Setup", L"Windows 11 Setup", L"Windows 11 Setup", L"Windows 11 Setup", L"Windows 11 Setup" },
    [STR_SUB_FREE]         = { L"free", L"frei", L"libre", L"libre", L"\x53EF\x7528" },
    [STR_PHASE_COPY]       = { L"Copying files", L"Dateien kopieren", L"Copiando archivos", L"Copie des fichiers", L"\x6B63\x5728\x590D\x5236\x6587\x4EF6" },
    [STR_PHASE_FINAL]      = { L"Drivers & Boot", L"Treiber & Boot", L"Controladores", L"Pilotes & Boot", L"\x9A71\x52A8\x4E0E\x5F15\x5BFC" },
    [STR_ZIP_CREATE]      = { L"Create Support ZIP", L"Support-ZIP erstellen", L"Crear ZIP de soporte", L"Cr\x00E9" L"er ZIP support", L"\x751F\x6210\x652F\x6301 ZIP" },
    [STR_ZIP_WORKING]     = { L"Collecting logs & building archive ...", L"Sammle Logs & erstelle ZIP-Archiv ...", L"Recopilando registros ...", L"Collecte des journaux en cours ...", L"\x6B63\x5728\x6536\x96C6\x65E5\x5FD7\x5E76\x6253\x5305 ..." },
    [STR_ZIP_OPEN_MON]    = { L"View Live Monitor ›", L"Live-Monitor \x00F6" L"ffnen ›", L"Ver Monitor en vivo ›", L"Voir Moniteur live ›", L"\x67E5\x770B\x5B9E\x65F6\x76D1\x63A7 ›" },

    [STR_CHK_FW]          = { L"UEFI Firmware", L"UEFI-Firmware", L"Firmware UEFI", L"Firmware UEFI", L"UEFI \x56FA\x4EF6" },
    [STR_CHK_DRV]         = { L"PS5 WinPE Drivers", L"PS5 WinPE-Treiber", L"Controladores WinPE", L"Pilotes WinPE", L"PS5 WinPE \x9A71\x52A8" },
    [STR_CHK_XHCI]        = { L"USB xHCI (1 MSI)", L"USB xHCI (1 MSI)", L"USB xHCI (1 MSI)", L"USB xHCI (1 MSI)", L"USB xHCI (1 MSI)" },
    [STR_CHK_INST_DRV]    = { L"Install Drive Speed", L"Installations-Laufwerk", L"Unidad instalaci\x00F3n", L"Disque installation", L"\x5B89\x88C5\x76D8\x901F\x5EA6" },
    [STR_CHK_TGT_DRV]     = { L"Target Drive Speed", L"Ziel-Laufwerk", L"Unidad destino", L"Disque cible", L"\x76EE\x6807\x76D8\x901F\x5EA6" },
    [STR_CHK_CKS]         = { L"CKS 2026 Policy", L"CKS 2026 Policy", L"Pol\x00EDtica CKS 2026", L"Politique CKS 2026", L"CKS 2026 \x7B56\x7565" },
    [STR_CHK_MON_ACT]     = { L"Install Activity ›", L"Installations-Aktivit\x00E4t ›", L"Actividad instalaci\x00F3n ›", L"Activit\x00E9 installation ›", L"\x5B89\x88C5\x6D3B\x52A8 ›" },

    [STR_MON_CARD]        = { L"LIVE INSTALLATION MONITOR", L"LIVE INSTALLATIONSMONITOR", L"MONITOR DE INSTALACI\x00D3N EN VIVO", L"MONITEUR D'INSTALLATION", L"\x5B9E\x65F6\x5B89\x88C5\x76D1\x63A7" },
    [STR_MON_LOG_CARD]    = { L"LIVE ACTIVITY & DRIVER LOG", L"LIVE-AKTIVIT\x00C4T & TREIBER-LOG", L"ACTIVIDAD Y REGISTRO", L"JOURNAL D'ACTIVIT\x00C9", L"\x5B9E\x65F6\x65E5\x5FD7\x4E0E\x9A71\x52A8\x72B6\x6001" },
    [STR_MON_WAIT_HEAD]   = { L"Waiting for Windows Setup", L"Warte auf Windows Setup", L"Esperando a Windows Setup", L"En attente de Windows Setup", L"\x7B49\x5F85 Windows \x5B89\x88C5" },
    [STR_MON_WAIT_SUB]    = {
        L"Pick your target disk in Windows Setup. Telemetry starts automatically.",
        L"Ziel-Laufwerk im Setup w\x00E4hlen. Monitor startet beim Kopieren.",
        L"Elige el disco destino en Setup. El monitor iniciar\x00E1 solo.",
        L"Choisissez le disque dans Setup. Le moniteur d\x00E9marrera seul.",
        L"\x5728\x5B89\x88C5\x7A97\x53E3\x9009\x62E9\x76EE\x6807\x78C1\x76D8\x540E\x5C06\x81EA\x52A8\x5F00\x59CB\x76D1\x63A7\x3002"
    },
    [STR_MON_ACTIVE]      = { L"Copying Windows files", L"Windows-Dateien kopieren", L"Copiando archivos", L"Copie en cours", L"\x6B63\x5728\x590D\x5236\x6587\x4EF6" },
    [STR_MON_FINAL]       = { L"Injecting PS5 drivers & boot", L"PS5-Treiber & Boot", L"Aplicando controladores", L"Injection des pilotes", L"\x6CE8\x5165 PS5 \x9A71\x52A8\x4E0E\x5F15\x5BFC" },
    [STR_MON_SLOW]        = { L"Low speed / flushing I/O", L"Geringe Rate / Flush", L"Velocidad baja", L"D\x00E9" L"bit faible", L"\x901F\x5EA6\x8F83\x4F4E / \x5237\x65B0\x4E2D" },
    [STR_MON_STALL]       = { L"Stalled >90 s — check drive/cable", L"Pause >90 s — Kabel pr\x00FC" L"fen", L"Detenido >90 s — revisar", L"Bloqu\x00E9 >90 s — v\x00E9rifier", L"\x8D85 90 \x79D2\x65E0\x8FDB\x5EA6 \x2014 \x8BF7\x68C0\x67E5" },
    [STR_MON_WRITTEN]     = { L"WRITTEN", L"KOPIERT", L"ESCRITO", L"\x00C9" L"CRIT", L"\x5DF2\x5199\x5165" },
    [STR_MON_SPEED]       = { L"THROUGHPUT", L"RATE", L"VELOCIDAD", L"D\x00C9" L"BIT", L"\x5B9E\x65F6\x901F\x7387" },
    [STR_MON_PHASE]       = { L"PHASE", L"PHASE", L"FASE", L"\x00C9TAPE", L"\x9636\x6BB5" },
    [STR_MON_ELAPSED]     = { L"ELAPSED", L"DAUER", L"TIEMPO", L"DUR\x00C9" L"E", L"\x5DF2\x7528\x65F6" },
    [STR_MON_GRAPH_CAP]   = { L"Write throughput (last 2 min)", L"Schreibrate (letzte 2 Min.)", L"Tasa de escritura (\x00FAltimos 2 min)", L"D\x00E9" L"bit d'\x00E9" L"criture (2 min)", L"\x5199\x5165\x901F\x7387\xFF08\x6700\x8FD1 2 \x5206\x949F\xFF09" },

    [STR_FOOT_WAIT]       = {
        L"Preparing — Setup starts automatically.",
        L"Vorbereitung — Setup geht gleich weiter.",
        L"Preparando — Setup continuar\x00E1 solo.",
        L"Pr\x00E9paration — Setup va continuer.",
        L"\x51C6\x5907\x4E2D \x2014 \x5373\x5C06\x81EA\x52A8\x7EE7\x7EED\x3002"
    },
    [STR_FOOT_READY]      = {
        L"Ready — continue in Windows Setup.",
        L"Bereit — im Windows-Setup fortfahren.",
        L"Listo — contin\x00FA" L"a en Windows Setup.",
        L"Pr\x00EAt — continuez dans Windows Setup.",
        L"\x5DF2\x5C31\x7EEA \x2014 \x8BF7\x5728 Windows \x5B89\x88C5\x7A97\x53E3\x7EE7\x7EED\x3002"
    },
    [STR_FOOT_WARN]       = {
        L"Notes present — check Health or PSWLOGS.",
        L"Hinweise vorhanden — siehe Status oder PSWLOGS.",
        L"Hay avisos — revisa Estado o PSWLOGS.",
        L"Remarques — voir Sant\x00E9 ou PSWLOGS.",
        L"\x6709\x63D0\x793A \x2014 \x8BF7\x67E5\x770B\x5065\x5EB7\x9875\x6216 PSWLOGS\x3002"
    },
    [STR_FOOT_INSTALL]    = {
        L"Console restarts automatically. Do not power off.",
        L"Neustart erfolgt automatisch. Nicht ausschalten.",
        L"Se reiniciar\x00E1 sola. No apagar.",
        L"Red\x00E9marrage automatique. Ne pas \x00E9teindre.",
        L"\x5B89\x88C5\x4F1A\x81EA\x52A8\x91CD\x542F\xFF0C\x8BF7\x52FF\x65AD\x7535\x3002"
    },
    [STR_STEP_LOAD_DRV]   = {
        L"Loading PS5 drivers",
        L"PS5-Treiber laden",
        L"Cargando controladores PS5",
        L"Chargement pilotes PS5",
        L"\x52A0\x8F7D PS5 \x9A71\x52A8"
    },
    [STR_STEP_USB_PREP]   = {
        L"Preparing USB & xHCI",
        L"USB & xHCI vorbereiten",
        L"Preparando USB y xHCI",
        L"Pr\x00E9paration USB & xHCI",
        L"\x51C6\x5907 USB \x4E0E xHCI"
    },
    [STR_STEP_SCAN_DISKS] = {
        L"Scanning drives & speed",
        L"Laufwerke & Speed pr\x00FC" L"fen",
        L"Analizando discos",
        L"Analyse des disques",
        L"\x626B\x63CF\x78C1\x76D8\x4E0E\x901F\x5EA6"
    },
    [STR_STEP_READY]      = {
        L"Ready — go on in Windows Setup.",
        L"Bereit — im Setup fortfahren.",
        L"Listo — sigue en Setup.",
        L"Pr\x00EAt — continuez dans Setup.",
        L"\x5C31\x7EEA \x2014 \x8BF7\x5728\x5B89\x88C5\x7A97\x53E3\x7EE7\x7EED\x3002"
    },
    [STR_WARN_HOME_IGNORED] = {
        L"Home/N/Edu unsupported — use Pro, Enterprise or LTSC.",
        L"Home/N/Edu nicht unterst\x00FCtzt — Pro/Enterprise/LTSC nutzen.",
        L"Home/N/Edu no compatible — usa Pro/Enterprise/LTSC.",
        L"Famille/N/Edu non support\x00E9s — Pro/Enterprise/LTSC requis.",
        L"\x4E0D\x652F\x6301 Home/N/Edu \x2014 \x8BF7\x9009 Pro/Enterprise/LTSC\x3002"
    },
    [STR_WARN_UNSUP_ONLY] = {
        L"No supported edition found (Pro / Enterprise required).",
        L"Keine unterst\x00FCtzte Edition (Pro / Enterprise n\x00F6tig).",
        L"Sin edici\x00F3n compatible (usa Pro / Enterprise).",
        L"Aucune \x00E9" L"dition compatible (Pro / Enterprise requis).",
        L"\x672A\x627E\x5230\x652F\x6301\x7248\x672C\xFF08\x9700 Pro / Enterprise\xFF09\x3002"
    },
    [STR_WARN_NO_TARGET] = {
        L"No target drive — connect a 2nd SSD or internal M.2.",
        L"Kein Ziellaufwerk — 2. SSD oder M.2 anschlie\x00DF" L"en.",
        L"Sin disco destino — conecta un SSD o M.2 interno.",
        L"Aucun disque cible — connectez un SSD ou M.2.",
        L"\x65E0\x76EE\x6807\x78C1\x76D8 \x2014 \x8BF7\x8FDE\x63A5\x7B2C 2 \x5757 SSD \x6216 M.2\x3002"
    },
    [STR_VAL_PENDING]     = { L"Pending", L"Ausstehend", L"Pendiente", L"En attente", L"\x7B49\x5F85\x4E2D" },
    [STR_VAL_NOT_CONN]    = { L"Not connected", L"Nicht verbunden", L"No conectado", L"Non connect\x00E9", L"\x672A\x8FDE\x63A5" },
    [STR_VAL_CHECK_MSI]   = { L"Check MSI", L"MSI pr\x00FC" L"fen", L"Revisar MSI", L"V\x00E9rifier MSI", L"\x68C0\x67E5 MSI" },
    [STR_VAL_MISSING]     = { L"Missing", L"Fehlt", L"Falta", L"Manquant", L"\x7F3A\x5931" },
    [STR_VAL_NO_DRIVE]    = { L"No drive", L"Kein Laufwerk", L"Sin unidad", L"Aucun disque", L"\x65E0\x78C1\x76D8" },
    [STR_LBL_FIRMWARE]    = { L"Firmware", L"Firmware", L"Firmware", L"Firmware", L"\x56FA\x4EF6" },
    [STR_MON_WAIT_LOG]    = {
        L"Waiting for Windows Setup file copy heartbeat ...",
        L"Warte auf Schreibstart von Windows Setup ...",
        L"Esperando actividad de copia de Windows Setup ...",
        L"En attente de copie Windows Setup ...",
        L"\x6B63\x5728\x7B49\x5F85 Windows \x5B89\x88C5\x7A0B\x5E8F\x5F00\x59CB\x590D\x5236 ..."
    },
    [STR_MON_GRAPH_AXIS]  = {
        L"2 min  |  0 - %d MB/s",
        L"2 Min.  |  0 - %d MB/s",
        L"2 min  |  0 - %d MB/s",
        L"2 min  |  0 - %d Mo/s",
        L"2 \x5206\x949F  |  0 - %d MB/s"
    },
    [STR_MON_LOG_START]   = {
        L"Target %lc:\\ active \x2014 monitoring copy & DISM activity",
        L"Ziel %lc:\\ aktiv \x2014 Kopier- & DISM-Aktivit\x00E4t wird \x00FC" L"berwacht",
        L"Destino %lc:\\ activo \x2014 monitorizando copia y DISM",
        L"Cible %lc:\\ active \x2014 suivi copie et DISM",
        L"\x76EE\x6807\x76D8 %lc:\\ \x5DF2\x6FC0\x6D3B \x2014 \x6B63\x5728\x76D1\x63A7\x590D\x5236\x4E0E DISM \x6D3B\x52A8"
    },
    [STR_MON_LOG_FINAL]   = {
        L"Offline drivers & boot config injected (finalizing)",
        L"Offline-Treiber & Boot-Konfiguration geschrieben (Abschluss)",
        L"Controladores offline y arranque aplicados (finalizando)",
        L"Pilotes hors-ligne et d\x00E9marrage inject\x00E9s (finalisation)",
        L"\x79BB\x7EBF\x9A71\x52A8\x4E0E\x5F15\x5BFC\x914D\x7F6E\x5DF2\x6CE8\x5165\xFF08\x6B63\x5728\x6536\x5C3E\xFF09"
    },
    [STR_MON_LOG_STALL]   = {
        L"WARNING: No disk growth >90s (check USB/NVMe or export ZIP)",
        L"WARNUNG: Kein Wachstum >90 s (USB/NVMe pr\x00FC" L"fen oder ZIP erstellen)",
        L"AVISO: Sin progreso >90 s (revisa USB/NVMe o crea ZIP)",
        L"ALERTE : Aucune progression >90 s (v\x00E9rifiez USB/NVMe ou ZIP)",
        L"\x8B66\x544A\xFF1A\x8D85\x8FC7 90 \x79D2\x65E0\x589E\x957F\xFF08\x8BF7\x68C0\x67E5 USB/NVMe \x6216\x5BFC\x51FA ZIP\xFF09"
    },
    [STR_MON_LOG_PROG]    = {
        L"Progress: %.2f GB written (avg %.0f MB/s, now %.0f MB/s)",
        L"Fortschritt: %.2f GB kopiert (\x00D8 %.0f MB/s, aktuell %.0f MB/s)",
        L"Progreso: %.2f GB escritos (media %.0f MB/s, actual %.0f MB/s)",
        L"Progression : %.2f Go \x00E9" L"crits (moy %.0f Mo/s, act %.0f Mo/s)",
        L"\x8FDB\x5EA6\xFF1A\x5DF2\x5199\x5165 %.2f GB\xFF08\x5E73\x5747 %.0f MB/s\xFF0C\x5F53\x524D %.0f MB/s\xFF09"
    },
    [STR_ZIP_ERR]         = {
        L"Support ZIP failed (exit %lu)",
        L"Support-ZIP fehlgeschlagen (Code %lu)",
        L"Error al crear ZIP (c\x00F3" L"digo %lu)",
        L"\x00C9" L"chec du ZIP support (code %lu)",
        L"\x652F\x6301 ZIP \x521B\x5EFA\x5931\x8D25\xFF08\x9000\x51FA\x7801 %lu\xFF09"
    },
    [STR_ZIP_THREAD_ERR]  = {
        L"Thread creation failed",
        L"Thread-Start fehlgeschlagen",
        L"Error al iniciar hilo",
        L"\x00C9" L"chec de cr\x00E9" L"ation du thread",
        L"\x521B\x5EFA\x7EBF\x7A0B\x5931\x8D25"
    },
    [STR_COMPAT_HEAD]     = {
        L"Compatibility Mode (Test Signing) Required",
        L"Kompatibilit\x00E4tsmodus (Testmodus) erforderlich",
        L"Modo de compatibilidad (Test Signing) requerido",
        L"Mode de compatibilit\x00E9 (Test Signing) requis",
        L"\x9700\x8981\x517C\x5BB9\x6A21\x5F0F\xFF08\x6D4B\x8BD5\x7B7E\x540D\xFF09"
    },
    [STR_COMPAT_SUB]      = {
        L"This Windows ISO cannot activate Secure Boot + CKS 2026.",
        L"Diese Windows-ISO kann Secure Boot + CKS 2026 nicht aktivieren.",
        L"Esta ISO de Windows no puede activar Secure Boot + CKS 2026.",
        L"Cette ISO Windows ne peut pas activer Secure Boot + CKS 2026.",
        L"\x6B64 Windows ISO \x65E0\x6CD5\x542F\x7528 Secure Boot + CKS 2026\x3002"
    },
    [STR_COMPAT_REASON_OLD] = {
        L"Detected Windows ISO build %ls predates the April 2026 CKS update (KB5083631, build 26100.8328+ / 26300+).",
        L"Erkanntes Windows-ISO-Build %ls ist \x00E4lter als das April-2026-CKS-Update (KB5083631, Build 26100.8328+ / 26300+).",
        L"La compilaci\x00F3n detectada (%ls) es anterior a abril de 2026 (KB5083631, build 26100.8328+ / 26300+).",
        L"La version d\x00E9tect\x00E9" L"e (%ls) est ant\x00E9rieure \x00E0 avril 2026 (KB5083631, build 26100.8328+ / 26300+).",
        L"\x68C0\x6D4B\x5230\x7684 ISO \x7248\x672C %ls \x65E9\x4E8E 2026 \x5E74 4 \x6708 CKS \x66F4\x65B0\xFF08KB5083631, 26100.8328+ / 26300+\xFF09\x3002"
    },
    [STR_COMPAT_REASON_ED] = {
        L"No supported Windows 11 Pro, Enterprise, or LTSC (non-N) edition was found (%ls).",
        L"Keine unterst\x00FCtzte Windows 11 Pro-, Enterprise- oder LTSC-Edition (ohne N) gefunden (%ls).",
        L"No se encontr\x00F3 ninguna edici\x00F3n compatible Pro, Enterprise o LTSC sin N (%ls).",
        L"Aucune \x00E9" L"dition compatible Pro, Enterprise ou LTSC sans N trouv\x00E9" L"e (%ls).",
        L"\x672A\x627E\x5230\x53D7\x652F\x6301\x7684 Windows 11 Pro / Enterprise / LTSC\xFF08\x975E N\xFF09\x7248\x672C\xFF08%ls\xFF09\x3002"
    },
    [STR_COMPAT_REASON_CIP] = {
        L"The PSWloader CKS 2026 policy file is missing on the installer drive (%ls).",
        L"Die PSWloader-CKS-2026-Policydatei fehlt auf dem Installationslaufwerk (%ls).",
        L"Falta el archivo de pol\x00EDtica CKS 2026 en la unidad instaladora (%ls).",
        L"Le fichier de strat\x00E9gie CKS 2026 manque sur le disque d'installation (%ls).",
        L"\x5B89\x88C5\x76D8\x4E0A\x7F3A\x5C11 PSWloader CKS 2026 \x7B56\x7565\x6587\x4EF6\xFF08%ls\xFF09\x3002"
    },
    [STR_COMPAT_BODY]     = {
        L"Continuing installs with Test Signing ON and Secure Boot OFF. Drivers work, but Anti-Cheat requires a newer Windows 11 Pro/Enterprise/LTSC ISO (April 2026+).",
        L"Beim Fortfahren wird Windows im Testmodus (Secure Boot AUS) installiert. Treiber laufen sicher; f\x00FCr Secure Boot & Anti-Cheat ist eine ISO ab April 2026+ n\x00F6tig.",
        L"Si contin\x00FA" L"as, se instalar\x00E1 en modo Test Signing (sin Secure Boot). Los drivers funcionan, pero Anti-Cheat requiere una ISO Pro/Enterprise/LTSC de abril 2026+.",
        L"En continuant, l'installation passe en mode Test Signing (Secure Boot d\x00E9sactiv\x00E9). Pilotes OK, mais Anti-Cheat exige une ISO Pro/Enterprise/LTSC d'avril 2026+.",
        L"\x7EE7\x7EED\x5C06\x4EE5\x6D4B\x8BD5\x7B7E\x540D\xFF08\x5173\x95ED Secure Boot\xFF09\x5B89\x88C5\x3002\x9A71\x52A8\x53EF\x7528\xFF0C\x4F46\x53CD\x4F5C\x5F0A\x9700 2026 \x5E74 4 \x6708+ \x7684 Pro/Enterprise/LTSC ISO\x3002"
    },
    [STR_COMPAT_CONTINUE] = {
        L"Continue with Fallback",
        L"Mit Fallback fortfahren",
        L"Continuar con Fallback",
        L"Continuer avec Fallback",
        L"\x4F7F\x7528\x517C\x5BB9\x6A21\x5F0F\x7EE7\x7EED"
    },
    [STR_COMPAT_CANCEL]   = {
        L"Cancel & Shut Down",
        L"Abbrechen & Ausschalten",
        L"Cancelar y Apagar",
        L"Annuler et \x00C9teindre",
        L"\x53D6\x6D88\x5E76\x5173\x673A"
    },
    [STR_COMPAT_KEYS]     = {
        L"\x2190/\x2192 Select  \x00B7  Enter Confirm  \x00B7  Esc Cancel",
        L"\x2190/\x2192 Ausw\x00E4hlen  \x00B7  Enter Best\x00E4tigen  \x00B7  Esc Abbrechen",
        L"\x2190/\x2192 Elegir  \x00B7  Enter Confirmar  \x00B7  Esc Cancelar",
        L"\x2190/\x2192 Choisir  \x00B7  Entr\x00E9" L"e Confirmer  \x00B7  \x00C9" L"chap Annuler",
        L"\x2190/\x2192 \x9009\x62E9  \x00B7  Enter \x786E\x8BA4  \x00B7  Esc \x53D6\x6D88"
    },
    [STR_SHUTDOWN_HEAD]   = {
        L"Shutting down ...",
        L"Ausschalten ...",
        L"Apagando ...",
        L"Extinction ...",
        L"\x6B63\x5728\x5173\x673A ..."
    },
    [STR_SHUTDOWN_SUB]    = {
        L"Cancelled. Prepare a newer Windows 11 Pro/Enterprise/LTSC ISO (April 2026+) and restart from GameOS.",
        L"Abgebrochen. Neuere Windows 11 Pro/Enterprise/LTSC ISO (April 2026+) nutzen und \x00FC" L"ber GameOS neu starten.",
        L"Cancelado. Prepara una ISO Pro/Enterprise/LTSC (abril 2026+) y reinicia desde GameOS.",
        L"Annul\x00E9" L". Pr\x00E9parez une ISO Pro/Enterprise/LTSC (avril 2026+) et red\x00E9marrez depuis GameOS.",
        L"\x5DF2\x53D6\x6D88\x3002\x8BF7\x51C6\x5907 2026 \x5E74 4 \x6708+ Windows 11 Pro/Enterprise/LTSC ISO \x5E76\x4ECE GameOS \x91CD\x542F\x3002"
    },
    [STR_TOOLS_CKS_TITLE] = {
        L"Activate Secure Boot + CKS",
        L"Secure Boot + CKS aktivieren",
        L"Activar Secure Boot + CKS",
        L"Activer Secure Boot + CKS",
        L"\x542F\x7528 Secure Boot + CKS"
    },
    [STR_TOOLS_CKS_DESC] = {
        L"Enable CKS on an existing Windows install (keeps all files & apps).",
        L"Aktiviert CKS auf bestehendem Windows (Dateien & Apps bleiben).",
        L"Activa CKS en un Windows existente (mantiene archivos y apps).",
        L"Active CKS sur un Windows existant (fichiers et apps conserv\x00E9s).",
        L"\x5728\x73B0\x6709 Windows \x4E0A\x542F\x7528 CKS\xFF08\x4FDD\x7559\x6587\x4EF6\x4E0E\x5E94\x7528\xFF09\x3002"
    },
    [STR_TOOLS_CKS_BTN] = {
        L"Activate",
        L"Aktivieren",
        L"Activar",
        L"Activer",
        L"\x542F\x7528"
    },
    [STR_TOOLS_CKS_RUNNING] = {
        L"Activating Secure Boot + CKS ...",
        L"Aktiviere Secure Boot + CKS ...",
        L"Activando Secure Boot + CKS ...",
        L"Activation de Secure Boot + CKS ...",
        L"\x6B63\x5728\x542F\x7528 Secure Boot + CKS ..."
    },
    [STR_TOOLS_CKS_OK] = {
        L"Activated - restart without USB stick.",
        L"Aktiviert - ohne USB-Stick neu starten.",
        L"Activado - reinicia sin el USB.",
        L"Activ\x00E9 - red\x00E9marrez sans la cl\x00E9 USB.",
        L"\x5DF2\x542F\x7528 - \x62D4\x51FA U \x76D8\x5E76\x91CD\x542F\x3002"
    },
    [STR_TOOLS_CKS_FAIL] = {
        L"Activation failed (exit %lu)",
        L"Aktivierung fehlgeschlagen (Code %lu)",
        L"Error al activar (c\x00F3" L"digo %lu)",
        L"\x00C9" L"chec d'activation (code %lu)",
        L"\x542F\x7528\x5931\x8D25\xFF08\x4EE3\x7801 %lu\xFF09"
    },
    [STR_TOOLS_BOT_TITLE] = {
        L"Safe USB BOT mode (default)",
        L"Sicherer USB-BOT-Modus (Standard)",
        L"Modo seguro USB BOT (predeterminado)",
        L"Mode s\x00E9" L"curis\x00E9 USB BOT (par d\x00E9" L"faut)",
        L"\x5B89\x5168 USB BOT \x6A21\x5F0F\xFF08\x9ED8\x8BA4\xFF09"
    },
    [STR_TOOLS_BOT_DESC] = {
        L"Default Bulk-Only mode for safe USB SSD stability. Experimental UASP toggle.",
        L"Standardm\x00E4\x00DFiger Bulk-Only-Modus f\x00FCr USB-SSDs. Experimenteller UASP-Schalter.",
        L"Modo Bulk-Only predeterminado para SSD USB. Selector UASP experimental.",
        L"Mode Bulk-Only par d\x00E9" L"faut pour la stabilit\x00E9 des SSD USB. Option UASP exp\x00E9rimentale.",
        L"\x9ED8\x8BA4 Bulk-Only \x6A21\x5F0F\x4EE5\x4FDD\x969C USB SSD \x7A33\x5B9A\x6027\x3002\x53EF\x5207\x6362\x5B9E\x9A8C\x6027 UASP\x3002"
    },
    [STR_TOOLS_BOT_BTN] = {
        L"Switch mode",
        L"Umschalten",
        L"Cambiar",
        L"Basculer",
        L"\x5207\x6362\x6A21\x5F0F"
    },
    [STR_TOOLS_BOT_RUNNING] = {
        L"Updating offline Windows USB mode ...",
        L"USB-Modus im Offline-Windows wird aktualisiert ...",
        L"Actualizando modo USB en Windows sin conexi\x00F3n ...",
        L"Mise \x00E0 jour du mode USB Windows hors ligne ...",
        L"\x6B63\x5728\x66F4\x65B0\x79BB\x7EBF Windows \x7684 USB \x6A21\x5F0F ..."
    },
    [STR_TOOLS_BOT_OK_BOT] = {
        L"Safe BOT mode enabled (%ls) \x2014 active on next boot.",
        L"Sicherer BOT-Modus aktiv (%ls) \x2014 gilt ab dem n\x00E4" L"chsten Start.",
        L"Modo seguro BOT activado (%ls) \x2014 activo en el pr\x00F3ximo inicio.",
        L"Mode s\x00E9" L"curis\x00E9 BOT activ\x00E9 (%ls) \x2014 actif au prochain d\x00E9marrage.",
        L"\x5DF2\x542F\x7528\x5B89\x5168 BOT \x6A21\x5F0F (%ls)\xFF0C\x4E0B\x6B21\x542F\x52A8\x751F\x6548\x3002"
    },
    [STR_TOOLS_BOT_OK_UASP] = {
        L"Experimental Native UASP enabled (%ls) \x2014 active on next boot.",
        L"Experimentelles natives UASP aktiv (%ls) \x2014 gilt ab dem n\x00E4" L"chsten Start.",
        L"Modo UASP nativo experimental activado (%ls) \x2014 activo en el pr\x00F3ximo inicio.",
        L"Mode UASP natif exp\x00E9rimental activ\x00E9 (%ls) \x2014 actif au prochain d\x00E9marrage.",
        L"\x5DF2\x542F\x7528\x5B9E\x9A8C\x6027\x539F\x751F UASP \x6A21\x5F0F (%ls)\xFF0C\x4E0B\x6B21\x542F\x52A8\x751F\x6548\x3002"
    },
    [STR_TOOLS_BOT_FAIL] = {
        L"Could not change USB mode (code %lu).",
        L"USB-Modus konnte nicht ge\x00E4ndert werden (Code %lu).",
        L"No se pudo cambiar el modo USB (c\x00F3" L"digo %lu).",
        L"Impossible de modifier le mode USB (code %lu).",
        L"\x65E0\x6CD5\x66F4\x6539 USB \x6A21\x5F0F\xFF08\x4EE3\x7801 %lu\xFF09\x3002"
    }
};

static const wchar_t *tr(PswStrId id)
{
    if (id < 0 || id >= STR_COUNT) return L"";
    int li = (int)gLang;
    if (li < 0 || li >= LANG_COUNT) li = 0;
    if (li == LANG_ZH && gHasCjkGlyphs == 0) li = LANG_EN;
    const wchar_t *s = kStr[id][li];
    return s ? s : kStr[id][0];
}

static const wchar_t *tr_step(const wchar_t *raw)
{
    if (!raw || !raw[0]) return L"";
    if (wcsstr(raw, L"Loading the PS5 drivers")) return tr(STR_STEP_LOAD_DRV);
    if (wcsstr(raw, L"Preparing the USB disks")) return tr(STR_STEP_USB_PREP);
    if (wcsstr(raw, L"Looking for the disks")) return tr(STR_STEP_SCAN_DISKS);
    if (wcsstr(raw, L"Scanning drives")) return tr(STR_STEP_SCAN_DISKS);
    if (wcsstr(raw, L"Ready - go on")) return tr(STR_STEP_READY);
    if (wcsstr(raw, L"Windows 11 Home is not supported")) return tr(STR_WARN_HOME_IGNORED);
    if (wcsstr(raw, L"Only unsupported Windows editions")) return tr(STR_WARN_UNSUP_ONLY);
    if (wcsstr(raw, L"Only the installer drive was found")) return tr(STR_WARN_NO_TARGET);
    return raw;
}

static void format_drive_verdict(const wchar_t *role, const wchar_t *port, const wchar_t *vcode,
                                 int rmbs, int wmbs, wchar_t *out, size_t cap)
{
    int is_inst = (role && !_wcsicmp(role, L"install"));
    wchar_t wpart[64] = L"";
    if (wmbs > 0) {
        if (gLang == LANG_DE)      swprintf(wpart, 64, L", %d MB/s Schr.", wmbs);
        else if (gLang == LANG_ES) swprintf(wpart, 64, L", %d MB/s escr.", wmbs);
        else if (gLang == LANG_FR) swprintf(wpart, 64, L", %d Mo/s \x00E9" L"cr.", wmbs);
        else if (gLang == LANG_ZH) swprintf(wpart, 64, L", \x5199\x5165 %d MB/s", wmbs);
        else                       swprintf(wpart, 64, L", %d MB/s write", wmbs);
    }

    if (!wcscmp(vcode, L"io_stall")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"I/O-H\x00E4nger \x00FC" L"ber %ls — Port/Kabel pr\x00FC" L"fen.", port);
        else if (gLang == LANG_ES) swprintf(out, cap, L"Bloqueo E/S en %ls — revisa cable o puerto.", port);
        else if (gLang == LANG_FR) swprintf(out, cap, L"Blocage E/S sur %ls — v\x00E9rifiez c\x00E2" L"ble/port.", port);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"%ls I/O \x5361\x987F \x2014 \x8BF7\x68C0\x67E5\x7EBF\x7F06\x6216\x7AEF\x53E3\x3002", port);
        else                       swprintf(out, cap, L"I/O stall over %ls — check cable or port.", port);
    } else if (!wcscmp(vcode, L"fast_port_hdd")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"HDD an %ls — SSD deutlich schneller.", port);
        else if (gLang == LANG_ES) swprintf(out, cap, L"HDD mec\x00E1nico en %ls — un SSD es mucho m\x00E1s r\x00E1pido.", port);
        else if (gLang == LANG_FR) swprintf(out, cap, L"Disque HDD sur %ls — un SSD est bien plus rapide.", port);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"%ls \x68C0\x6D4B\x5230\x673A\x68B0\x786C\x76D8 \x2014 SSD \x66F4\x5FEB\x3002", port);
        else                       swprintf(out, cap, L"Mechanical HDD on %ls — SSD is much faster.", port);
    } else if (!wcscmp(vcode, L"fast_port_slow_media")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"Langsames Medium (%d MB/s) — %ls.", rmbs, is_inst ? L"USB-SSD schneller" : L"SSD empfohlen");
        else if (gLang == LANG_ES) swprintf(out, cap, L"Medio lento (%d MB/s) — se recomienda SSD.", rmbs);
        else if (gLang == LANG_FR) swprintf(out, cap, L"M\x00E9" L"dia lent (%d Mo/s) — SSD recommand\x00E9.", rmbs);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"\x4ECB\x8D28\x8F83\x6162 (%d MB/s) \x2014 \x5EFA\x8BAE\x4F7F\x7528 SSD\x3002", rmbs);
        else                       swprintf(out, cap, L"Slow media (%d MB/s) — SSD recommended.", rmbs);
    } else if (!wcscmp(vcode, L"usb3_on_usb2_port")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"USB 3 an USB 2.0 Front — hinten oder Type-C 10G nutzen!");
        else if (gLang == LANG_ES) swprintf(out, cap, L"USB 3 en puerto USB 2.0 — usa USB trasero o Type-C.");
        else if (gLang == LANG_FR) swprintf(out, cap, L"USB 3 sur port USB 2.0 — utilisez l'arri\x00E8re ou Type-C.");
        else if (gLang == LANG_ZH) swprintf(out, cap, L"USB 3 \x63D2\x5728 USB 2.0 \x7AEF\x53E3 \x2014 \x8BF7\x6539\x63D2\x80CC\x9762 USB 3.2 \x6216 Type-C\xFF01");
        else                       swprintf(out, cap, L"USB 3 on USB 2.0 port — move to rear USB 3.2 or Type-C!");
    } else if (!wcscmp(vcode, L"usb2_port_slow")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"USB 2.0 (%d MB/s) — Installation dauert l\x00E4nger.", rmbs);
        else if (gLang == LANG_ES) swprintf(out, cap, L"USB 2.0 (%d MB/s) — instalaci\x00F3n m\x00E1s lenta.", rmbs);
        else if (gLang == LANG_FR) swprintf(out, cap, L"USB 2.0 (%d Mo/s) — installation plus lente.", rmbs);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"USB 2.0 (%d MB/s) \x2014 \x5B89\x88C5\x8017\x65F6\x8F83\x957F\x3002", rmbs);
        else                       swprintf(out, cap, L"USB 2.0 (%d MB/s) — slower than USB 3.x or NVMe.", rmbs);
    } else if (!wcscmp(vcode, L"nvme_slow")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"NVMe ungew\x00F6hnlich langsam (%d MB/s) — Status pr\x00FC" L"fen.", rmbs);
        else if (gLang == LANG_ES) swprintf(out, cap, L"NVMe inusualmente lento (%d MB/s) — revisa Estado.", rmbs);
        else if (gLang == LANG_FR) swprintf(out, cap, L"NVMe inhabituellement lent (%d Mo/s) — v\x00E9rifiez Sant\x00E9.", rmbs);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"NVMe \x901F\x5EA6\x5F02\x5E38\x7F13\x6162 (%d MB/s) \x2014 \x8BF7\x68C0\x67E5\x5065\x5EB7\x72B6\x6001\x3002", rmbs);
        else                       swprintf(out, cap, L"NVMe unusually slow (%d MB/s) — check Health.", rmbs);
    } else {
        if (gLang == LANG_DE)      swprintf(out, cap, L"%ls — optimale Geschwindigkeit (%d MB/s%ls).", port, rmbs, wpart);
        else if (gLang == LANG_ES) swprintf(out, cap, L"%ls — velocidad \x00F3ptima (%d MB/s%ls).", port, rmbs, wpart);
        else if (gLang == LANG_FR) swprintf(out, cap, L"%ls — vitesse optimale (%d Mo/s%ls).", port, rmbs, wpart);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"%ls \x2014 \x901F\x5EA6\x6700\x4F73 (%d MB/s%ls)\x3002", port, rmbs, wpart);
        else                       swprintf(out, cap, L"%ls — optimal speed (%d MB/s%ls).", port, rmbs, wpart);
    }
}

static void tr_port_label(const wchar_t *raw, wchar_t *out, size_t cap)
{
    if (!raw || !raw[0]) { lstrcpynW(out, L"-", (int)cap); return; }
    if (gLang == LANG_EN) { lstrcpynW(out, raw, (int)cap); return; }
    if (!_wcsicmp(raw, L"Internal M.2 NVMe")) {
        lstrcpynW(out, gLang == LANG_DE ? L"Interner M.2 NVMe" :
                       gLang == LANG_ES ? L"M.2 NVMe interno" :
                       gLang == LANG_FR ? L"M.2 NVMe interne" : L"\x5185\x7F6E M.2 NVMe", (int)cap);
        return;
    }
    if (wcsstr(raw, L"USB 3.2") && wcsstr(raw, L"Back")) {
        lstrcpynW(out, gLang == LANG_DE ? L"USB 3.2 (10G) Hinten" :
                       gLang == LANG_ES ? L"USB 3.2 (10G) Trasero" :
                       gLang == LANG_FR ? L"USB 3.2 (10G) Arri\x00E8re" : L"\x80CC\x9762 USB 3.2 (10G)", (int)cap);
        return;
    }
    if (wcsstr(raw, L"Type-C") && wcsstr(raw, L"2.0")) {
        lstrcpynW(out, gLang == LANG_DE ? L"Type-C Front (USB 2.0)" :
                       gLang == LANG_ES ? L"Type-C Frontal (USB 2.0)" :
                       gLang == LANG_FR ? L"Type-C Fa\x00E7" L"ade (USB 2.0)" : L"\x524D\x7F6E Type-C (USB 2.0)", (int)cap);
        return;
    }
    if (wcsstr(raw, L"Type-C")) {
        lstrcpynW(out, gLang == LANG_DE ? L"Type-C Front (10G)" :
                       gLang == LANG_ES ? L"Type-C Frontal (10G)" :
                       gLang == LANG_FR ? L"Type-C Fa\x00E7" L"ade (10G)" : L"\x524D\x7F6E Type-C (10G)", (int)cap);
        return;
    }
    if (wcsstr(raw, L"USB 2.0") && wcsstr(raw, L"Back")) {
        lstrcpynW(out, gLang == LANG_DE ? L"USB 2.0 Hinten" :
                       gLang == LANG_ES ? L"USB 2.0 Trasero" :
                       gLang == LANG_FR ? L"USB 2.0 Arri\x00E8re" : L"\x80CC\x9762 USB 2.0", (int)cap);
        return;
    }
    if (wcsstr(raw, L"USB 2.0") && wcsstr(raw, L"Front")) {
        lstrcpynW(out, gLang == LANG_DE ? L"USB 2.0 Front" :
                       gLang == LANG_ES ? L"USB 2.0 Frontal" :
                       gLang == LANG_FR ? L"USB 2.0 Fa\x00E7" L"ade" : L"\x524D\x7F6E USB 2.0", (int)cap);
        return;
    }
    lstrcpynW(out, raw, (int)cap);
}

/* Draw crisp vector flag at (x,y,w,h) using 4x supersampled DIB */
static void draw_flag(HDC dc, int lang, int x, int y, int w, int h, COLORREF bg)
{
    int nW = w * 4, nH = h * 4;
    HDC m = CreateCompatibleDC(dc);
    HBITMAP b = CreateCompatibleBitmap(dc, nW, nH);
    HGDIOBJ ob = SelectObject(m, b);
    RECT rAll = { 0, 0, nW, nH };
    HBRUSH brBg = CreateSolidBrush(bg); FillRect(m, &rAll, brBg); DeleteObject(brBg);

    #define FRECT(rx,ry,rw,rh,col) do { RECT rr={(int)((rx)*nW/60.0),(int)((ry)*nH/40.0),(int)(((rx)+(rw))*nW/60.0),(int)(((ry)+(rh))*nH/40.0)}; HBRUSH bb=CreateSolidBrush(col); FillRect(m,&rr,bb); DeleteObject(bb); } while(0)
    switch (lang) {
    case LANG_EN: {
        FRECT(0, 0, 60, 40, RGB(0x01, 0x21, 0x69));
        HPEN pw = CreatePen(PS_SOLID, (nW * 7) / 60, RGB(0xFF, 0xFF, 0xFF));
        HPEN pr = CreatePen(PS_SOLID, (nW * 3) / 60, RGB(0xC8, 0x10, 0x2E));
        HGDIOBJ op = SelectObject(m, pw);
        MoveToEx(m, 0, 0, NULL); LineTo(m, nW, nH); MoveToEx(m, nW, 0, NULL); LineTo(m, 0, nH);
        SelectObject(m, pr);
        MoveToEx(m, 0, 0, NULL); LineTo(m, nW, nH); MoveToEx(m, nW, 0, NULL); LineTo(m, 0, nH);
        SelectObject(m, op); DeleteObject(pw); DeleteObject(pr);
        FRECT(0, 15, 60, 10, RGB(0xFF, 0xFF, 0xFF));
        FRECT(25, 0, 10, 40, RGB(0xFF, 0xFF, 0xFF));
        FRECT(0, 17, 60, 6,  RGB(0xC8, 0x10, 0x2E));
        FRECT(27, 0, 6,  40, RGB(0xC8, 0x10, 0x2E));
        break;
    }
    case LANG_DE:
        FRECT(0, 0,  60, 14, RGB(0x11, 0x11, 0x11));
        FRECT(0, 13, 60, 14, RGB(0xDD, 0x00, 0x00));
        FRECT(0, 26, 60, 14, RGB(0xFF, 0xCE, 0x00));
        break;
    case LANG_ES:
        FRECT(0, 0,  60, 10, RGB(0xAA, 0x15, 0x1B));
        FRECT(0, 10, 60, 20, RGB(0xF1, 0xBF, 0x00));
        FRECT(0, 30, 60, 10, RGB(0xAA, 0x15, 0x1B));
        FRECT(13, 14, 7, 9,  RGB(0xAA, 0x15, 0x1B));
        FRECT(14, 16, 5, 6,  RGB(0xF1, 0xBF, 0x00));
        break;
    case LANG_FR:
        FRECT(0,  0, 20, 40, RGB(0x00, 0x26, 0x54));
        FRECT(20, 0, 20, 40, RGB(0xFF, 0xFF, 0xFF));
        FRECT(40, 0, 20, 40, RGB(0xED, 0x29, 0x39));
        break;
    case LANG_ZH: {
        FRECT(0, 0, 60, 40, RGB(0xDE, 0x29, 0x10));
        HBRUSH bs = CreateSolidBrush(RGB(0xFF, 0xDE, 0x00));
        HGDIOBJ obs = SelectObject(m, bs);
        HPEN np = (HPEN)GetStockObject(NULL_PEN);
        HGDIOBJ onp = SelectObject(m, np);
        POINT star[5] = {
            { nW*11/60, nH*5/40 }, { nW*15/60, nH*17/40 }, { nW*5/60, nH*10/40 },
            { nW*17/60, nH*10/40 }, { nW*7/60, nH*17/40 }
        };
        SetPolyFillMode(m, WINDING);
        Polygon(m, star, 5);
        int dots[4][2] = { {22,6},{26,10},{26,16},{22,21} };
        for (int i = 0; i < 4; i++) {
            int cx = dots[i][0] * nW / 60, cy = dots[i][1] * nH / 40, cr = nW * 2 / 60;
            Ellipse(m, cx - cr, cy - cr, cx + cr, cy + cr);
        }
        SelectObject(m, onp); SelectObject(m, obs); DeleteObject(bs);
        break;
    }
    }
    #undef FRECT

    SetStretchBltMode(dc, HALFTONE); SetBrushOrgEx(dc, 0, 0, NULL);
    StretchBlt(dc, x, y, w, h, m, 0, 0, nW, nH, SRCCOPY);
    HBRUSH eb = CreateSolidBrush(RGB(0x3A, 0x3A, 0x3A));
    RECT rb = { x, y, x + w, y + h }; FrameRect(dc, &rb, eb); DeleteObject(eb);
    SelectObject(m, ob); DeleteObject(b); DeleteDC(m);
}

#endif
