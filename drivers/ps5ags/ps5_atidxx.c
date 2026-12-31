/*
 * Minimal AMD AGS DirectX 11 extension fallback shim (atidxx64.dll / atidxx32.dll).
 *
 * When atiadlxx.dll / atiadlxy.dll are exposed in System32 / SysWOW64 so games
 * (Crimson Desert, Battlefield, UE5 titles, etc.) can read RadeonSoftwareVersion
 * through amd_ags_x64.dll -> agsInitialize() instead of showing "Installed version: 0.0.0",
 * agsDriverExtensionsDX11_CreateDevice() requires atidxx64.dll / atidxx32.dll to load.
 *
 * Without AmdD3D11CreateDeviceExt / AmdD3D11CreateDeviceAndSwapChainExt, AGS
 * automatically calls standard d3d11.dll!D3D11CreateDevice /
 * D3D11CreateDeviceAndSwapChain. Returning E_NOTIMPL from AmdDxExtCreate11
 * cleanly reports zero proprietary AMD DX11 extensions while returning
 * AGS_SUCCESS (0) with a valid ID3D11Device* and ID3D11DeviceContext*.
 */
#include <windows.h>

#ifndef E_NOTIMPL
#define E_NOTIMPL ((HRESULT)0x80004001L)
#endif

__declspec(dllexport) HRESULT __cdecl AmdDxExtCreate11(void* pDevice, void** ppExt)
{
    (void)pDevice;
    if (ppExt != NULL) {
        *ppExt = NULL;
    }
    return E_NOTIMPL;
}

BOOL WINAPI DllMain(HINSTANCE hinstDLL, DWORD fdwReason, LPVOID lpvReserved)
{
    (void)hinstDLL;
    (void)lpvReserved;
    if (fdwReason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(hinstDLL);
    }
    return TRUE;
}
