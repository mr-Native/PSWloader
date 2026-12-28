/* pswui_i18n.h - Localization & vector flags for PSWloader WinPE Dashboard (EN / DE / ES / FR / PT / zh-CN) */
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
    LANG_PT = 4,
    LANG_ZH = 5,
    LANG_COUNT = 6
} PswLang;

static PswLang gLang = LANG_EN;
static int gHasCjkGlyphs = -1;

static const wchar_t * const kLangCodes[LANG_COUNT]  = { L"en", L"de", L"es", L"fr", L"pt", L"zh-CN" };
static const wchar_t * const kLangBadges[LANG_COUNT] = { L"EN", L"DE", L"ES", L"FR", L"PT", L"ZH" };
static const wchar_t * const kLangNames[LANG_COUNT]  = {
    L"English",
    L"Deutsch",
    L"Espa\x00F1ol",
    L"Fran\x00E7" L"ais",
    L"Portugu\x00EAs",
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
    STR_DIAG_HEAD,
    STR_DIAG_SUB,
    STR_DIAG_HIGHLIGHT,
    STR_DIAG_BODY,
    STR_DIAG_KEEP,
    STR_DIAG_OFF,
    STR_DIAG_KEYS,
    STR_SMOOTH_HEAD,
    STR_SMOOTH_SUB,
    STR_SMOOTH_HIGHLIGHT,
    STR_SMOOTH_BODY,
    STR_SMOOTH_ON,
    STR_SMOOTH_OFF,
    STR_SMOOTH_KEYS,
    STR_TOOLS_DIAG_TITLE,
    STR_TOOLS_DIAG_DESC,
    STR_TOOLS_DIAG_ON,
    STR_TOOLS_DIAG_OFF,
    STR_TOOLS_ADV_TITLE,
    STR_TOOLS_ADV_HINT,
    STR_COMPACT_WARN,
    STR_COMPACT_PROB,
    STR_WELCOME_HEAD,
    STR_WELCOME_SUB,
    STR_NOTGT_HEAD,
    STR_NOTGT_SUB,
    STR_NOTGT_BODY,
    STR_NOTGT_SCANNING,
    STR_NOTGT_RESCAN,
    STR_NOTGT_SHUTDOWN,
    STR_NOTGT_CONT,
    STR_NOTGT_KEYS,
    STR_COUNT
} PswStrId;

static const wchar_t * const kStr[STR_COUNT][LANG_COUNT] = {
    [STR_TAB_OVERVIEW] = { L"Overview", L"\x00DC" L"bersicht", L"Resumen", L"Aper\x00E7u", L"Vis\x00E3o geral", L"\x6982\x89C8" },
    [STR_TAB_HW]       = { L"Hardware", L"Hardware", L"Hardware", L"Mat\x00E9riel", L"Hardware", L"\x786C\x4EF6" },
    [STR_TAB_HEALTH]   = { L"Status", L"Status", L"Estado", L"\x00C9tat", L"Estado", L"\x72B6\x6001" },
    [STR_TAB_MON]      = { L"Progress", L"Fortschritt", L"Progreso", L"Progression", L"Progresso", L"\x8FDB\x5EA6" },
    [STR_TAB_TOOLS]    = { L"Settings", L"Einstellungen", L"Ajustes", L"Param\x00E8tres", L"Defini\x00E7\x00F5" L"es", L"\x8BBE\x7F6E" },
    [STR_CHOOSE_LANG] = {
        L"Choose your language",
        L"Sprache w\x00E4hlen",
        L"Elige tu idioma",
        L"Choisissez votre langue",
        L"Escolhe o teu idioma",
        L"\x9009\x62E9\x8BED\x8A00"
    },
    [STR_CONTINUE] = {
        L"Continue",
        L"Weiter",
        L"Continuar",
        L"Continuer",
        L"Continuar",
        L"\x7EE7\x7EED"
    },
    [STR_LANG_HINT] = {
        L"Used for Setup and Dashboard. You can change it later in Settings.",
        L"F\x00FCr Setup und Dashboard. Kann sp\x00E4ter in den Einstellungen ge\x00E4ndert werden.",
        L"Para Setup y el Panel. Puedes cambiarlo despu\x00E9s en Ajustes.",
        L"Pour Setup et le Dashboard. Modifiable ensuite dans Param\x00E8tres.",
        L"Para o Setup e o Painel. Podes alterar mais tarde em Defini\x00E7\x00F5" L"es.",
        L"\x7528\x4E8E\x5B89\x88C5\x4E0E\x9762\x677F\xFF0C\x7A0D\x540E\x53EF\x5728\x8BBE\x7F6E\x4E2D\x66F4\x6539\x3002"
    },
    [STR_LANG_KEYS] = {
        L"Left / Right: Select  \x00B7  Enter: Continue",
        L"Links / Rechts: Ausw\x00E4hlen  \x00B7  Enter: Weiter",
        L"Izq. / Der.: Elegir  \x00B7  Enter: Continuar",
        L"Gauche / Droite : Choisir  \x00B7  Entr\x00E9" L"e : Continuer",
        L"Esq. / Dir.: Selecionar  \x00B7  Enter: Continuar",
        L"Left / Right \x9009\x62E9  \x00B7  Enter \x7EE7\x7EED"
    },

    [STR_CHECKING_HEAD] = {
        L"Preparing PS5 ...",
        L"PS5 wird vorbereitet ...",
        L"Preparando PS5 ...",
        L"Pr\x00E9paration de la PS5 ...",
        L"A preparar a PS5 ...",
        L"\x6B63\x5728\x51C6\x5907 PS5 ..."
    },
    [STR_CHECKING_SUB] = {
        L"Loading drivers and checking connected drives.",
        L"Treiber werden geladen und Laufwerke gepr\x00FC" L"ft.",
        L"Cargando controladores y comprobando discos.",
        L"Chargement des pilotes et v\x00E9rification des disques.",
        L"A carregar controladores e a verificar discos.",
        L"\x6B63\x5728\x52A0\x8F7D\x9A71\x52A8\x5E76\x68C0\x67E5\x78C1\x76D8\x3002"
    },
    [STR_RESTART_HEAD] = {
        L"Quick restart needed",
        L"Kurzer Neustart n\x00F6tig",
        L"Reinicio r\x00E1pido necesario",
        L"Court red\x00E9marrage requis",
        L"Rein\x00ED" L"cio r\x00E1pido necess\x00E1rio",
        L"\x9700\x8981\x77ED\x6682\x91CD\x542F"
    },
    [STR_RESTART_SUB1] = {
        L"Restarting once so Windows Setup loads the PS5 drivers",
        L"Die Konsole startet einmal neu, damit Windows Setup die PS5-Treiber l\x00E4" L"dt",
        L"Reiniciando una vez para que Windows Setup cargue los controladores PS5",
        L"Un red\x00E9marrage est n\x00E9" L"cessaire pour charger les pilotes PS5",
        L"A reiniciar uma vez para o Windows Setup carregar os controladores PS5",
        L"\x6B63\x5728\x91CD\x542F\x4EE5\x4F7F Windows \x5B89\x88C5\x7A0B\x5E8F\x52A0\x8F7D PS5 \x9A71\x52A8"
    },
    [STR_RESTART_SUB2] = {
        L"and sees all connected drives.",
        L"und alle angeschlossenen Laufwerke erkennt.",
        L"y detecte todos los discos conectados.",
        L"et d\x00E9tecter tous les disques connect\x00E9s.",
        L"e detetar todos os discos ligados.",
        L"\x5E76\x8BC6\x522B\x6240\x6709\x5DF2\x8FDE\x63A5\x7684\x78C1\x76D8\x3002"
    },
    [STR_PREP_CARD] = {
        L"Setup",
        L"Vorbereitung",
        L"Preparaci\x00F3n",
        L"Pr\x00E9paration",
        L"Prepara\x00E7\x00E3o",
        L"\x51C6\x5907"
    },
    [STR_DRIVES_CARD] = {
        L"Drives",
        L"Laufwerke",
        L"Discos",
        L"Disques",
        L"Unidades",
        L"\x78C1\x76D8"
    },
    [STR_NO_DRIVES] = {
        L"No drives detected yet.",
        L"Noch keine Laufwerke erkannt.",
        L"A\x00FAn no se han detectado discos.",
        L"Aucun disque d\x00E9tect\x00E9 pour l'instant.",
        L"Nenhuma unidade detetada ainda.",
        L"\x5C1A\x672A\x68C0\x6D4B\x5230\x78C1\x76D8\x3002"
    },
    [STR_ROLE_INSTALL] = { L"Install stick", L"Installations-Stick", L"USB instalador", L"Cl\x00E9 install.", L"USB instalador", L"\x5B89\x88C5\x76D8" },
    [STR_ROLE_TARGET]  = { L"Target drive",  L"Ziellaufwerk",        L"Disco destino",  L"Disque cible", L"Disco destino",   L"\x76EE\x6807\x76D8" },
    [STR_ROLE_OTHER]   = { L"Drive",         L"Laufwerk",            L"Disco",          L"Disque", L"Unidade",         L"\x78C1\x76D8" },
    [STR_INSTALL_HEAD] = {
        L"Installing Windows",
        L"Windows wird installiert",
        L"Instalando Windows",
        L"Installation de Windows",
        L"A instalar o Windows",
        L"\x6B63\x5728\x5B89\x88C5 Windows"
    },
    [STR_INSTALL_SUB_OK] = {
        L"Copying Windows files ...",
        L"Windows-Dateien werden kopiert ...",
        L"Copiando archivos de Windows ...",
        L"Copie des fichiers Windows ...",
        L"A copiar ficheiros do Windows ...",
        L"\x6B63\x5728\x590D\x5236 Windows \x6587\x4EF6 ..."
    },
    [STR_INSTALL_SUB_WARN] = {
        L"Ready — check Status for notes.",
        L"Bereit — Details unter Status.",
        L"Listo — revisa Estado para ver avisos.",
        L"Pr\x00EAt — voir \x00C9tat pour les remarques.",
        L"Pronto \x2014 consulta Estado para avisos.",
        L"\x5DF2\x5C31\x7EEA \x2014 \x8BF7\x5728\x72B6\x6001\x4E2D\x67E5\x770B\x63D0\x793A\x3002"
    },
    [STR_COMPACT_BTN] = { L"Simple view", L"Einfache Ansicht", L"Vista simple", L"Vue simple", L"Vista simples", L"\x7B80\x6D01\x89C6\x56FE" },
    [STR_EXPAND_BTN]  = { L"Details", L"Details", L"Detalles", L"D\x00E9tails", L"Detalhes", L"\x8BE6\x60C5" },
    [STR_SIDE_OK]     = { L"Ready", L"Bereit", L"Listo", L"Pr\x00EAt", L"Pronto", L"\x5C31\x7EEA" },
    [STR_SIDE_NOTE]   = { L"Note", L"Hinweis", L"Aviso", L"Remarque", L"Aviso", L"\x63D0\x793A" },
    [STR_SIDE_PROB]   = { L"Problem", L"Problem", L"Problema", L"Probl\x00E8me", L"Problema", L"\x95EE\x9898" },
    [STR_FACT_CONSOLE]   = { L"Console", L"Konsole", L"Consola", L"Console", L"Consola", L"\x4E3B\x673A" },
    [STR_FACT_PSWLOADER] = { L"PSWloader", L"PSWloader", L"PSWloader", L"PSWloader", L"PSWloader", L"PSWloader" },
    [STR_FACT_SETUP]     = { L"Setup", L"Setup", L"Setup", L"Setup", L"Setup", L"\x5B89\x88C5" },
    [STR_FACT_FW]        = { L"Firmware", L"Firmware", L"Firmware", L"Firmware", L"Firmware", L"\x56FA\x4EF6" },
    [STR_FACT_XHCI]      = { L"USB", L"USB", L"USB", L"USB", L"USB", L"USB" },
    [STR_FACT_RAM]       = { L"Memory", L"RAM", L"Memoria", L"M\x00E9moire", L"Mem\x00F3ria", L"\x5185\x5B58" },
    [STR_STORAGE_CAP]    = { L"Drives", L"Laufwerke", L"Discos", L"Disques", L"Unidades", L"\x78C1\x76D8" },
    [STR_HW_CAP]         = { L"System", L"System", L"Sistema", L"Syst\x00E8me", L"Sistema", L"\x7CFB\x7EDF" },
    [STR_HEALTH_SUB_READY] = { L"Everything is ready for Windows Setup.", L"Alles bereit f\x00FCr das Windows-Setup.", L"Todo listo para el instalador de Windows.", L"Tout est pr\x00EAt pour l'installation de Windows.", L"Tudo pronto para o Windows Setup.", L"\x4E00\x5207\x5C31\x7EEA\xFF0C\x53EF\x4EE5\x7EE7\x7EED\x5B89\x88C5 Windows\x3002" },
    [STR_HEALTH_SUB_WARN]  = { L"There are notes below you should check.", L"Unten gibt es Hinweise, die du pr\x00FC" L"fen solltest.", L"Hay avisos abajo que conviene revisar.", L"Il y a des remarques \x00E0 v\x00E9rifier ci-dessous.", L"H\x00E1 avisos abaixo que deves verificar.", L"\x4E0B\x65B9\x6709\x9700\x8981\x68C0\x67E5\x7684\x63D0\x793A\x3002" },
    [STR_NEEDS_ATT]        = { L"Notes", L"Hinweise", L"Avisos", L"Remarques", L"Avisos", L"\x63D0\x793A" },
    [STR_GRP_SYSBOOT]      = { L"System", L"System", L"Sistema", L"Syst\x00E8me", L"Sistema", L"\x7CFB\x7EDF" },
    [STR_GRP_STORAGE]      = { L"Drives", L"Laufwerke", L"Discos", L"Disques", L"Unidades", L"\x78C1\x76D8" },
    [STR_TOOLS_ZIP_TITLE]  = { L"Support ZIP", L"Support-ZIP", L"ZIP de soporte", L"ZIP de support", L"ZIP de suporte", L"\x652F\x6301 ZIP" },
    [STR_TOOLS_ZIP_DESC]   = { L"Save installation logs to a drive if asked for support.", L"Speichert Setup-Logs auf ein Laufwerk (nur f\x00FCr Support).", L"Guarda registros de instalaci\x00F3n (solo para soporte).", L"Enregistre les journaux sur un disque (support uniquement).", L"Guarda registos de instala\x00E7\x00E3o (apenas para suporte).", L"\x5C06\x5B89\x88C5\x65E5\x5FD7\x4FDD\x5B58\x5230\x78C1\x76D8\xFF08\x4EC5\x6392\x67E5\x65F6\x4F7F\x7528\xFF09\x3002" },
    [STR_TOOLS_LANG_TITLE] = { L"Language", L"Sprache", L"Idioma", L"Langue", L"Idioma", L"\x8BED\x8A00" },
    [STR_TOOLS_LANG_DESC]  = { L"Used for Setup and the Windows Dashboard.", L"Gilt f\x00FCr das Setup und sp\x00E4ter im Dashboard.", L"Idioma para el instalador y el Panel.", L"Langue pour le Setup et le Dashboard.", L"Para o Setup e o Painel.", L"\x7528\x4E8E\x5B89\x88C5\x7A0B\x5E8F\x548C Windows \x9762\x677F\x3002" },
    [STR_ZIP_BTN_SHORT]    = { L"Create Support ZIP", L"Support-ZIP", L"Crear ZIP", L"Cr\x00E9" L"er ZIP", L"Criar ZIP", L"\x521B\x5EFA ZIP" },
    [STR_LBL_CPU]          = { L"CPU", L"CPU", L"CPU", L"CPU", L"CPU", L"\x5904\x7406\x5668" },
    [STR_LBL_GPU]          = { L"GPU", L"Grafik", L"Gr\x00E1" L"ficos", L"GPU", L"GPU", L"\x663E\x5361" },
    [STR_LBL_USBM2]        = { L"USB / M.2", L"USB / M.2", L"USB / M.2", L"USB / M.2", L"USB / M.2", L"USB / M.2" },
    [STR_LBL_NET]          = { L"Network", L"Netzwerk", L"Red", L"R\x00E9" L"seau", L"Rede", L"\x7F51\x7EDC" },
    [STR_LBL_SECURITY]     = { L"Security", L"Sicherheit", L"Seguridad", L"S\x00E9" L"curit\x00E9", L"Seguran\x00E7" L"a", L"\x5B89\x5168" },
    [STR_STATUS_READY]     = { L"Ready", L"Bereit", L"Listo", L"Pr\x00EAt", L"Pronto", L"\x5C31\x7EEA" },
    [STR_STATUS_PREP]      = { L"Preparing", L"Wird vorbereitet", L"Preparando", L"Pr\x00E9paration", L"A preparar", L"\x51C6\x5907\x4E2D" },
    [STR_STATUS_INST]      = { L"Installing", L"Wird installiert", L"Instalando", L"Installation", L"A instalar", L"\x5B89\x88C5\x4E2D" },
    [STR_SUB_SETUP]        = { L"Windows 11 Setup", L"Windows 11 Setup", L"Windows 11 Setup", L"Windows 11 Setup", L"Windows 11 Setup", L"Windows 11 \x5B89\x88C5" },
    [STR_SUB_FREE]         = { L"free", L"frei", L"libre", L"libre", L"livre", L"\x53EF\x7528" },
    [STR_PHASE_COPY]       = { L"Copying files", L"Kopiert Dateien", L"Copiando archivos", L"Copie des fichiers", L"A copiar ficheiros", L"\x590D\x5236\x6587\x4EF6" },
    [STR_PHASE_FINAL]      = { L"Drivers & boot", L"Treiber & Boot", L"Drivers y arranque", L"Pilotes & boot", L"Controladores e arranque", L"\x9A71\x52A8\x4E0E\x5F15\x5BFC" },
    [STR_ZIP_CREATE]      = { L"Create Support ZIP", L"Support-ZIP erstellen", L"Crear ZIP de soporte", L"Cr\x00E9" L"er ZIP support", L"Criar ZIP de suporte", L"\x751F\x6210\x652F\x6301 ZIP" },
    [STR_ZIP_WORKING]     = { L"Saving logs ...", L"Logs werden gespeichert ...", L"Guardando registros ...", L"Enregistrement des journaux ...", L"A guardar registos ...", L"\x6B63\x5728\x4FDD\x5B58\x65E5\x5FD7 ..." },
    [STR_ZIP_OPEN_MON]    = { L"Progress \x203A", L"Fortschritt \x203A", L"Progreso \x203A", L"Progression \x203A", L"Progresso \x203A", L"\x8FDB\x5EA6 \x203A" },

    [STR_CHK_FW]          = { L"UEFI firmware", L"UEFI-Firmware", L"Firmware UEFI", L"Firmware UEFI", L"Firmware UEFI", L"UEFI \x56FA\x4EF6" },
    [STR_CHK_DRV]         = { L"PS5 drivers", L"PS5-Treiber", L"Controladores PS5", L"Pilotes PS5", L"Controladores PS5", L"PS5 \x9A71\x52A8" },
    [STR_CHK_XHCI]        = { L"USB controller", L"USB-Controller", L"Controlador USB", L"Contr\x00F4leur USB", L"Controlador USB", L"USB \x63A7\x5236\x5668" },
    [STR_CHK_INST_DRV]    = { L"Install stick", L"Installations-Stick", L"USB instalador", L"Cl\x00E9 installation", L"USB instalador", L"\x5B89\x88C5\x76D8" },
    [STR_CHK_TGT_DRV]     = { L"Target drive", L"Ziellaufwerk", L"Disco destino", L"Disque cible", L"Disco destino", L"\x76EE\x6807\x76D8" },
    [STR_CHK_CKS]         = { L"Secure Boot / CKS", L"Secure Boot / CKS", L"Secure Boot / CKS", L"Secure Boot / CKS", L"Secure Boot / CKS", L"\x5B89\x5168\x542F\x52A8 / CKS" },
    [STR_CHK_MON_ACT]     = { L"Copy progress \x203A", L"Kopierfortschritt \x203A", L"Progreso \x203A", L"Progression \x203A", L"Progresso \x203A", L"\x590D\x5236\x8FDB\x5EA6 \x203A" },

    [STR_MON_CARD]        = { L"Progress", L"Fortschritt", L"Progreso", L"Progression", L"Progresso", L"\x5B89\x88C5\x8FDB\x5EA6" },
    [STR_MON_LOG_CARD]    = { L"Activity", L"Aktivit\x00E4t", L"Actividad", L"Activit\x00E9", L"Atividade", L"\x6D3B\x52A8\x8BB0\x5F55" },
    [STR_MON_WAIT_HEAD]   = { L"Waiting for Windows Setup", L"Wartet auf Windows-Setup", L"Esperando a Windows Setup", L"En attente de Windows Setup", L"\x00C0 espera do Windows Setup", L"\x7B49\x5F85 Windows \x5B89\x88C5" },
    [STR_MON_WAIT_SUB]    = {
        L"Choose your target drive in Windows Setup. Copy speed and progress will appear here automatically.",
        L"W\x00E4hle im Windows-Setup das Ziellaufwerk aus. Sobald Dateien kopiert werden, siehst du hier den Fortschritt.",
        L"Elige el disco destino en Windows Setup. El progreso aparecer\x00E1 aqu\x00ED autom\x00E1ticamente.",
        L"Choisissez le disque cible dans Windows Setup. La progression s'affichera ici automatiquement.",
        L"Escolhe o disco destino no Windows Setup. O progresso aparecer\x00E1 aqui automaticamente.",
        L"\x8BF7\x5728 Windows \x5B89\x88C5\x7A97\x53E3\x9009\x62E9\x76EE\x6807\x78C1\x76D8\xFF0C\x5F00\x59CB\x590D\x5236\x540E\x8FDB\x5EA6\x5C06\x81EA\x52A8\x663E\x793A\x3002"
    },
    [STR_MON_ACTIVE]      = { L"Copying files", L"Kopiert Dateien", L"Copiando archivos", L"Copie en cours", L"A copiar ficheiros", L"\x6B63\x5728\x590D\x5236\x6587\x4EF6" },
    [STR_MON_FINAL]       = { L"Finishing setup", L"Schlie\x00DFt Einrichtung ab", L"Finalizando", L"Finalisation", L"A concluir", L"\x6B63\x5728\x5B8C\x6210\x8BBE\x7F6E" },
    [STR_MON_SLOW]        = { L"Slow write speed", L"Langsame \x00DC" L"bertragung", L"Velocidad baja", L"D\x00E9" L"bit faible", L"Velocidade baixa", L"\x5199\x5165\x8F83\x6162" },
    [STR_MON_STALL]       = { L"No progress for 90 s \x2014 check cable", L"Seit 90 s kein Fortschritt \x2014 Kabel pr\x00FC" L"fen", L"Sin progreso >90 s \x2014 revisa el cable", L"Bloqu\x00E9 >90 s \x2014 v\x00E9rifiez le c\x00E2" L"ble", L"Sem progresso >90 s \x2014 verifica o cabo", L"\x8D85 90 \x79D2\x65E0\x8FDB\x5EA6 \x2014 \x8BF7\x68C0\x67E5\x7EBF\x7F06" },
    [STR_MON_WRITTEN]     = { L"Copied", L"Kopiert", L"Copiado", L"Copi\x00E9", L"Copiado", L"\x5DF2\x5199\x5165" },
    [STR_MON_SPEED]       = { L"Speed", L"Tempo", L"Velocidad", L"D\x00E9" L"bit", L"Velocidade", L"\x901F\x5EA6" },
    [STR_MON_PHASE]       = { L"Step", L"Schritt", L"Paso", L"\x00C9tape", L"Passo", L"\x9636\x6BB5" },
    [STR_MON_ELAPSED]     = { L"Time", L"Zeit", L"Tiempo", L"Dur\x00E9" L"e", L"Tempo", L"\x7528\x65F6" },
    [STR_MON_GRAPH_CAP]   = { L"Write speed (last 2 min)", L"Schreibrate (letzte 2 Min.)", L"Velocidad de escritura (2 min)", L"D\x00E9" L"bit d'\x00E9" L"criture (2 min)", L"Velocidade de escrita (2 min)", L"\x5199\x5165\x901F\x5EA6\xFF08\x6700\x8FD1 2 \x5206\x949F\xFF09" },

    [STR_FOOT_WAIT]       = {
        L"Preparing ...",
        L"Wird vorbereitet ...",
        L"Preparando ...",
        L"Pr\x00E9paration ...",
        L"A preparar ...",
        L"\x51C6\x5907\x4E2D ..."
    },
    [STR_FOOT_READY]      = {
        L"Ready \x2014 continue in Windows Setup.",
        L"Bereit \x2014 im Windows-Setup fortfahren.",
        L"Listo \x2014 contin\x00FA" L"a en Windows Setup.",
        L"Pr\x00EAt \x2014 continuez dans Windows Setup.",
        L"Pronto \x2014 continua no Windows Setup.",
        L"\x5DF2\x5C31\x7EEA \x2014 \x8BF7\x5728 Windows \x5B89\x88C5\x7A97\x53E3\x7EE7\x7EED\x3002"
    },
    [STR_FOOT_WARN]       = {
        L"Ready \x2014 check Status for notes.",
        L"Bereit \x2014 Hinweise unter Status pr\x00FC" L"fen.",
        L"Listo \x2014 revisa Estado para ver avisos.",
        L"Pr\x00EAt \x2014 v\x00E9rifiez \x00C9tat.",
        L"Pronto \x2014 consulta Estado para avisos.",
        L"\x5DF2\x5C31\x7EEA \x2014 \x8BF7\x67E5\x770B\x72B6\x6001\x63D0\x793A\x3002"
    },
    [STR_FOOT_INSTALL]    = {
        L"Console will restart automatically. Do not power off.",
        L"Neustart erfolgt automatisch. Konsole nicht ausschalten.",
        L"Se reiniciar\x00E1 sola. No la apagues.",
        L"Red\x00E9marrage automatique. Ne pas \x00E9teindre.",
        L"Rein\x00ED" L"cio autom\x00E1tico. N\x00E3o desligues a consola.",
        L"\x5B89\x88C5\x4F1A\x81EA\x52A8\x91CD\x542F\xFF0C\x8BF7\x52FF\x65AD\x7535\x3002"
    },
    [STR_STEP_LOAD_DRV]   = {
        L"Loading PS5 drivers ...",
        L"PS5-Treiber werden geladen ...",
        L"Cargando controladores PS5 ...",
        L"Chargement des pilotes PS5 ...",
        L"A carregar controladores PS5 ...",
        L"\x6B63\x5728\x52A0\x8F7D PS5 \x9A71\x52A8 ..."
    },
    [STR_STEP_USB_PREP]   = {
        L"Preparing USB ports ...",
        L"USB-Anschl\x00FCsse werden vorbereitet ...",
        L"Preparando puertos USB ...",
        L"Pr\x00E9paration des ports USB ...",
        L"A preparar portas USB ...",
        L"\x6B63\x5728\x51C6\x5907 USB \x7AEF\x53E3 ..."
    },
    [STR_STEP_SCAN_DISKS] = {
        L"Checking drives ...",
        L"Laufwerke werden gepr\x00FC" L"ft ...",
        L"Comprobando discos ...",
        L"V\x00E9rification des disques ...",
        L"A verificar discos ...",
        L"\x6B63\x5728\x68C0\x67E5\x78C1\x76D8 ..."
    },
    [STR_STEP_READY]      = {
        L"Ready \x2014 continue in Windows Setup.",
        L"Bereit \x2014 im Windows-Setup fortfahren.",
        L"Listo \x2014 contin\x00FA" L"a en Windows Setup.",
        L"Pr\x00EAt \x2014 continuez dans Windows Setup.",
        L"Pronto \x2014 continua no Windows Setup.",
        L"\x5DF2\x5C31\x7EEA \x2014 \x8BF7\x5728 Windows \x5B89\x88C5\x7A97\x53E3\x7EE7\x7EED\x3002"
    },
    [STR_WARN_HOME_IGNORED] = {
        L"Home/N/Edu not supported \x2014 choose Pro, Enterprise or LTSC.",
        L"Home/N/Edu wird nicht unterst\x00FCtzt \x2014 Pro, Enterprise oder LTSC w\x00E4hlen.",
        L"Home/N/Edu no compatible \x2014 elige Pro, Enterprise o LTSC.",
        L"Famille/N/Edu non support\x00E9s \x2014 choisissez Pro, Enterprise ou LTSC.",
        L"Home/N/Edu n\x00E3o suportado \x2014 escolhe Pro, Enterprise ou LTSC.",
        L"\x4E0D\x652F\x6301 Home/N/Edu \x2014 \x8BF7\x9009\x62E9 Pro / Enterprise / LTSC\x3002"
    },
    [STR_WARN_UNSUP_ONLY] = {
        L"No supported Windows edition found (Pro or Enterprise needed).",
        L"Keine passende Windows-Edition gefunden (Pro oder Enterprise n\x00F6tig).",
        L"Sin edici\x00F3n compatible (se necesita Pro o Enterprise).",
        L"Aucune \x00E9" L"dition compatible (Pro ou Enterprise requis).",
        L"Sem edi\x00E7\x00E3o suportada (Pro ou Enterprise necess\x00E1rio).",
        L"\x672A\x627E\x5230\x652F\x6301\x7684\x7248\x672C\xFF08\x9700 Pro \x6216 Enterprise\xFF09\x3002"
    },
    [STR_WARN_NO_TARGET] = {
        L"No target drive found \x2014 connect a second SSD or M.2 drive.",
        L"Kein Ziellaufwerk gefunden \x2014 zweite SSD oder interne M.2 anschlie\x00DF" L"en.",
        L"Sin disco destino \x2014 conecta un segundo SSD o M.2 interno.",
        L"Aucun disque cible \x2014 connectez un second SSD ou M.2 interne.",
        L"Sem disco destino \x2014 liga um segundo SSD ou M.2 interno.",
        L"\x672A\x627E\x5230\x76EE\x6807\x78C1\x76D8 \x2014 \x8BF7\x8FDE\x63A5\x7B2C\x4E8C\x5757 SSD \x6216\x5185\x7F6E M.2\x3002"
    },
    [STR_VAL_PENDING]     = { L"Checking", L"Wird gepr\x00FC" L"ft", L"Comprobando", L"V\x00E9rification", L"A verificar", L"\x68C0\x67E5\x4E2D" },
    [STR_VAL_NOT_CONN]    = { L"Not connected", L"Nicht angeschlossen", L"No conectado", L"Non connect\x00E9", L"N\x00E3o ligado", L"\x672A\x8FDE\x63A5" },
    [STR_VAL_CHECK_MSI]   = { L"Check driver", L"Treiber pr\x00FC" L"fen", L"Revisar driver", L"V\x00E9rifier pilote", L"Verificar controlador", L"\x68C0\x67E5\x9A71\x52A8" },
    [STR_VAL_MISSING]     = { L"Not active", L"Nicht aktiv", L"Inactivo", L"Inactif", L"Inativo", L"\x672A\x542F\x7528" },
    [STR_VAL_NO_DRIVE]    = { L"No drive", L"Kein Laufwerk", L"Sin disco", L"Aucun disque", L"Sem disco", L"\x65E0\x78C1\x76D8" },
    [STR_LBL_FIRMWARE]    = { L"Firmware", L"Firmware", L"Firmware", L"Firmware", L"Firmware", L"\x56FA\x4EF6" },
    [STR_MON_WAIT_LOG]    = {
        L"No file copy running yet.",
        L"Noch kein Kopiervorgang aktiv.",
        L"A\x00FAn no se est\x00E1n copiando archivos.",
        L"Aucune copie en cours.",
        L"Nenhuma c\x00F3pia em curso ainda.",
        L"\x5C1A\x672A\x5F00\x59CB\x590D\x5236\x6587\x4EF6\x3002"
    },
    [STR_MON_GRAPH_AXIS]  = {
        L"0 \x2013 %d MB/s",
        L"0 \x2013 %d MB/s",
        L"0 \x2013 %d MB/s",
        L"0 \x2013 %d Mo/s",
        L"0 \x2013 %d MB/s",
        L"0 \x2013 %d MB/s"
    },
    [STR_MON_LOG_START]   = {
        L"Installing to %lc:\\",
        L"Installation auf %lc:\\ gestartet",
        L"Instalando en %lc:\\",
        L"Installation sur %lc:\\",
        L"A instalar em %lc:\\",
        L"\x5F00\x59CB\x5B89\x88C5\x5230 %lc:\\"
    },
    [STR_MON_LOG_FINAL]   = {
        L"PS5 drivers and boot files written.",
        L"PS5-Treiber und Bootdateien geschrieben.",
        L"Controladores PS5 y arranque aplicados.",
        L"Pilotes PS5 et fichiers de d\x00E9marrage \x00E9" L"crits.",
        L"Controladores PS5 e ficheiros de arranque gravados.",
        L"PS5 \x9A71\x52A8\x548C\x5F15\x5BFC\x6587\x4EF6\x5DF2\x5199\x5165\x3002"
    },
    [STR_MON_LOG_STALL]   = {
        L"No progress for 90 s \x2014 check drive or cable.",
        L"Seit 90 s kein Fortschritt \x2014 Laufwerk oder Kabel pr\x00FC" L"fen.",
        L"Sin progreso >90 s \x2014 revisa el disco o cable.",
        L"Aucune avanc\x00E9" L"e depuis 90 s \x2014 v\x00E9rifiez disque ou c\x00E2" L"ble.",
        L"Sem progresso >90 s \x2014 verifica o disco ou cabo.",
        L"\x8D85\x8FC7 90 \x79D2\x65E0\x8FDB\x5EA6 \x2014 \x8BF7\x68C0\x67E5\x78C1\x76D8\x6216\x7EBF\x7F06\x3002"
    },
    [STR_MON_LOG_PROG]    = {
        L"%.2f GB copied (avg %.0f MB/s, now %.0f MB/s)",
        L"%.2f GB kopiert (\x00D8 %.0f MB/s, aktuell %.0f MB/s)",
        L"%.2f GB copiados (media %.0f MB/s, ahora %.0f MB/s)",
        L"%.2f Go copi\x00E9s (moy %.0f Mo/s, act %.0f Mo/s)",
        L"%.2f GB copiados (m\x00E9" L"dia %.0f MB/s, agora %.0f MB/s)",
        L"\x5DF2\x590D\x5236 %.2f GB\xFF08\x5E73\x5747 %.0f MB/s\xFF0C\x5F53\x524D %.0f MB/s\xFF09"
    },
    [STR_ZIP_ERR]         = {
        L"Could not create ZIP (code %lu).",
        L"ZIP konnte nicht erstellt werden (Code %lu).",
        L"No se pudo crear el ZIP (c\x00F3" L"digo %lu).",
        L"Impossible de cr\x00E9" L"er le ZIP (code %lu).",
        L"N\x00E3o foi poss\x00EDvel criar o ZIP (c\x00F3" L"digo %lu).",
        L"\x65E0\x6CD5\x521B\x5EFA ZIP\xFF08\x4EE3\x7801 %lu\xFF09\x3002"
    },
    [STR_ZIP_THREAD_ERR]  = {
        L"Could not start task.",
        L"Aktion konnte nicht gestartet werden.",
        L"No se pudo iniciar la tarea.",
        L"Impossible de lancer la t\x00E2" L"che.",
        L"N\x00E3o foi poss\x00EDvel iniciar a tarefa.",
        L"\x65E0\x6CD5\x542F\x52A8\x4EFB\x52A1\x3002"
    },
    [STR_COMPAT_HEAD]     = {
        L"Older Windows ISO detected",
        L"\x00C4ltere Windows-ISO erkannt",
        L"ISO de Windows antigua detectada",
        L"Ancienne ISO Windows d\x00E9tect\x00E9" L"e",
        L"ISO do Windows antiga detetada",
        L"\x68C0\x6D4B\x5230\x8F83\x65E7\x7684 Windows ISO"
    },
    [STR_COMPAT_SUB]      = {
        L"Secure Boot + CKS 2026 cannot be enabled with this image.",
        L"Mit diesem Image l\x00E4sst sich Secure Boot + CKS 2026 nicht aktivieren.",
        L"Esta imagen no permite activar Secure Boot + CKS 2026.",
        L"Cette image ne permet pas d'activer Secure Boot + CKS 2026.",
        L"Esta imagem n\x00E3o permite ativar Secure Boot + CKS 2026.",
        L"\x6B64\x955C\x50CF\x65E0\x6CD5\x542F\x7528 Secure Boot + CKS 2026\x3002"
    },
    [STR_COMPAT_REASON_OLD] = {
        L"Windows build %ls is older than April 2026 (KB5083631, build 26100.8328+ / 26300+).",
        L"Windows-Build %ls ist \x00E4lter als April 2026 (KB5083631, Build 26100.8328+ / 26300+).",
        L"La versi\x00F3n %ls es anterior a abril de 2026 (KB5083631, build 26100.8328+ / 26300+).",
        L"La version %ls est ant\x00E9rieure \x00E0 avril 2026 (KB5083631, build 26100.8328+ / 26300+).",
        L"A compila\x00E7\x00E3o %ls \x00E9 anterior a abril de 2026 (KB5083631, build 26100.8328+ / 26300+).",
        L"Windows \x7248\x672C %ls \x65E9\x4E8E 2026 \x5E74 4 \x6708\xFF08KB5083631, 26100.8328+ / 26300+\xFF09\x3002"
    },
    [STR_COMPAT_REASON_ED] = {
        L"No supported Windows 11 Pro, Enterprise, or LTSC (non-N) edition found (%ls).",
        L"Keine unterst\x00FCtzte Windows 11 Pro-, Enterprise- oder LTSC-Edition (ohne N) gefunden (%ls).",
        L"No se encontr\x00F3 ninguna edici\x00F3n Pro, Enterprise o LTSC sin N (%ls).",
        L"Aucune \x00E9" L"dition Pro, Enterprise ou LTSC sans N trouv\x00E9" L"e (%ls).",
        L"Nenhuma edi\x00E7\x00E3o Pro, Enterprise ou LTSC sem N encontrada (%ls).",
        L"\x672A\x627E\x5230\x53D7\x652F\x6301\x7684 Windows 11 Pro / Enterprise / LTSC\xFF08\x975E N\xFF09\x7248\x672C\xFF08%ls\xFF09\x3002"
    },
    [STR_COMPAT_REASON_CIP] = {
        L"The CKS 2026 policy file is missing on the install stick (%ls).",
        L"Die CKS-2026-Datei fehlt auf dem Installations-Stick (%ls).",
        L"Falta el archivo de pol\x00EDtica CKS 2026 en el USB (%ls).",
        L"Le fichier CKS 2026 manque sur la cl\x00E9 d'installation (%ls).",
        L"Falta o ficheiro da pol\x00EDtica CKS 2026 no USB (%ls).",
        L"\x5B89\x88C5\x76D8\x4E0A\x7F3A\x5C11 CKS 2026 \x7B56\x7565\x6587\x4EF6\xFF08%ls\xFF09\x3002"
    },
    [STR_COMPAT_BODY]     = {
        L"You can still install in Test Signing mode (Secure Boot off). Drivers work normally, but games with Anti-Cheat need a newer Windows 11 Pro/Enterprise/LTSC ISO (April 2026+).",
        L"Du kannst trotzdem im Testmodus (ohne Secure Boot) installieren. Treiber funktionieren normal, aber Spiele mit Anti-Cheat brauchen eine neuere Windows 11 Pro/Enterprise/LTSC-ISO (ab April 2026).",
        L"Puedes instalar en modo Test Signing (sin Secure Boot). Los drivers funcionan, pero los juegos con Anti-Cheat necesitan una ISO Pro/Enterprise/LTSC de abril 2026+.",
        L"Vous pouvez quand m\x00EAme installer en mode Test Signing (Secure Boot d\x00E9sactiv\x00E9). Pilotes OK, mais Anti-Cheat exige une ISO Pro/Enterprise/LTSC d'avril 2026+.",
        L"Podes instalar em modo Test Signing (sem Secure Boot). Os controladores funcionam, mas jogos com Anti-Cheat requerem uma ISO Pro/Enterprise/LTSC de abril 2026+.",
        L"\x4F60\x4ECD\x53EF\x4EE5\x6D4B\x8BD5\x7B7E\x540D\x6A21\x5F0F\xFF08\x5173\x95ED Secure Boot\xFF09\x5B89\x88C5\x3002\x9A71\x52A8\x53EF\x6B63\x5E38\x4F7F\x7528\xFF0C\x4F46\x53CD\x4F5C\x5F0A\x6E38\x620F\x9700 2026 \x5E74 4 \x6708+ ISO\x3002"
    },
    [STR_COMPAT_CONTINUE] = {
        L"Continue with Fallback",
        L"Mit Fallback weiter",
        L"Continuar con Fallback",
        L"Continuer avec Fallback",
        L"Continuar com Fallback",
        L"\x4F7F\x7528\x517C\x5BB9\x6A21\x5F0F\x7EE7\x7EED"
    },
    [STR_COMPAT_CANCEL]   = {
        L"Cancel & Shut Down",
        L"Abbrechen & Ausschalten",
        L"Cancelar y Apagar",
        L"Annuler et \x00C9teindre",
        L"Cancelar e Desligar",
        L"\x53D6\x6D88\x5E76\x5173\x673A"
    },
    [STR_COMPAT_KEYS]     = {
        L"Left / Right: Select  \x00B7  Enter: Confirm  \x00B7  Esc: Cancel",
        L"Links / Rechts: Ausw\x00E4hlen  \x00B7  Enter: Best\x00E4tigen  \x00B7  Esc: Abbrechen",
        L"Izq. / Der.: Elegir  \x00B7  Enter: Confirmar  \x00B7  Esc: Cancelar",
        L"Gauche / Droite : Choisir  \x00B7  Entr\x00E9" L"e : Confirmer  \x00B7  \x00C9" L"chap : Annuler",
        L"Esq. / Dir.: Selecionar  \x00B7  Enter: Confirmar  \x00B7  Esc: Cancelar",
        L"Left / Right \x9009\x62E9  \x00B7  Enter \x786E\x8BA4  \x00B7  Esc \x53D6\x6D88"
    },
    [STR_SHUTDOWN_HEAD]   = {
        L"Shutting down ...",
        L"Wird ausgeschaltet ...",
        L"Apagando ...",
        L"Extinction ...",
        L"A desligar ...",
        L"\x6B63\x5728\x5173\x673A ..."
    },
    [STR_SHUTDOWN_SUB]    = {
        L"Use a newer Windows 11 Pro/Enterprise/LTSC ISO (April 2026+) and start PSWloader again.",
        L"Nutze eine neuere Windows 11 Pro/Enterprise/LTSC-ISO (ab April 2026) und starte PSWloader neu.",
        L"Usa una ISO de Windows 11 Pro/Enterprise/LTSC (abril 2026+) y vuelve a iniciar PSWloader.",
        L"Utilisez une ISO Windows 11 Pro/Enterprise/LTSC (avril 2026+) puis relancez PSWloader.",
        L"Usa uma ISO do Windows 11 Pro/Enterprise/LTSC (abril 2026+) e inicia novamente o PSWloader.",
        L"\x8BF7\x4F7F\x7528 2026 \x5E74 4 \x6708+ Windows 11 Pro/Enterprise/LTSC ISO \x5E76\x91CD\x65B0\x542F\x52A8 PSWloader\x3002"
    },
    [STR_TOOLS_CKS_TITLE] = {
        L"Activate Secure Boot + CKS",
        L"Secure Boot + CKS aktivieren",
        L"Activar Secure Boot + CKS",
        L"Activer Secure Boot + CKS",
        L"Ativar Secure Boot + CKS",
        L"\x542F\x7528 Secure Boot + CKS"
    },
    [STR_TOOLS_CKS_DESC] = {
        L"Only for an existing Windows installation without CKS.",
        L"Nur f\x00FCr ein bereits installiertes Windows ohne CKS.",
        L"Solo para un Windows ya instalado sin CKS.",
        L"Uniquement pour un Windows d\x00E9j\x00E0 install\x00E9 sans CKS.",
        L"Apenas para um Windows j\x00E1 instalado sem CKS.",
        L"\x4EC5\x7528\x4E8E\x5DF2\x5B89\x88C5\x4F46\x672A\x542F\x7528 CKS \x7684 Windows\x3002"
    },
    [STR_TOOLS_CKS_BTN] = {
        L"Activate",
        L"Aktivieren",
        L"Activar",
        L"Activer",
        L"Ativar",
        L"\x542F\x7528"
    },
    [STR_TOOLS_CKS_RUNNING] = {
        L"Activating Secure Boot + CKS ...",
        L"Aktiviere Secure Boot + CKS ...",
        L"Activando Secure Boot + CKS ...",
        L"Activation de Secure Boot + CKS ...",
        L"A ativar Secure Boot + CKS ...",
        L"\x6B63\x5728\x542F\x7528 Secure Boot + CKS ..."
    },
    [STR_TOOLS_CKS_OK] = {
        L"Done \x2014 restart without the USB stick.",
        L"Fertig \x2014 ohne USB-Stick neu starten.",
        L"Listo \x2014 reinicia sin el USB.",
        L"Termin\x00E9 \x2014 red\x00E9marrez sans la cl\x00E9 USB.",
        L"Conclu\x00ED" L"do \x2014 reinicia sem o USB.",
        L"\x5DF2\x5B8C\x6210 \x2014 \x8BF7\x62D4\x51FA U \x76D8\x5E76\x91CD\x542F\x3002"
    },
    [STR_TOOLS_CKS_FAIL] = {
        L"Activation failed (code %lu).",
        L"Aktivierung fehlgeschlagen (Code %lu).",
        L"Error al activar (c\x00F3" L"digo %lu).",
        L"\x00C9" L"chec d'activation (code %lu).",
        L"Falha ao ativar (c\x00F3" L"digo %lu).",
        L"\x542F\x7528\x5931\x8D25\xFF08\x4EE3\x7801 %lu\xFF09\x3002"
    },
    [STR_TOOLS_BOT_TITLE] = {
        L"Safe USB BOT mode (default)",
        L"Sicherer USB-BOT-Modus (Standard)",
        L"Modo seguro USB BOT (predeterminado)",
        L"Mode s\x00E9" L"curis\x00E9 USB BOT (par d\x00E9" L"faut)",
        L"Modo seguro USB BOT (predefinido)",
        L"\x5B89\x5168 USB BOT \x6A21\x5F0F\xFF08\x9ED8\x8BA4\xFF09"
    },
    [STR_TOOLS_BOT_DESC] = {
        L"Keep default unless troubleshooting an external USB SSD.",
        L"Standard beibehalten. Nur bei USB-SSD-Tests umschalten.",
        L"Mantener por defecto salvo pruebas con SSD USB.",
        L"Garder par d\x00E9" L"faut sauf test sur SSD USB.",
        L"Manter predefinido salvo testes com SSD USB.",
        L"\x9664\x975E\x6392\x67E5 USB SSD \x95EE\x9898\xFF0C\x5426\x5219\x8BF7\x4FDD\x6301\x9ED8\x8BA4\x3002"
    },
    [STR_TOOLS_BOT_BTN] = {
        L"Switch",
        L"Umschalten",
        L"Cambiar",
        L"Basculer",
        L"Alternar",
        L"\x5207\x6362"
    },
    [STR_TOOLS_BOT_RUNNING] = {
        L"Updating USB mode ...",
        L"USB-Modus wird ge\x00E4ndert ...",
        L"Actualizando modo USB ...",
        L"Mise \x00E0 jour du mode USB ...",
        L"A atualizar modo USB ...",
        L"\x6B63\x5728\x66F4\x65B0 USB \x6A21\x5F0F ..."
    },
    [STR_TOOLS_BOT_OK_BOT] = {
        L"Safe BOT enabled (%ls) \x2014 applies on next boot.",
        L"Sicherer BOT-Modus aktiv (%ls) \x2014 ab dem n\x00E4" L"chsten Start.",
        L"Modo seguro BOT activado (%ls) \x2014 en el pr\x00F3ximo inicio.",
        L"Mode BOT activ\x00E9 (%ls) \x2014 au prochain d\x00E9marrage.",
        L"Modo BOT seguro ativado (%ls) \x2014 no pr\x00F3ximo arranque.",
        L"\x5DF2\x542F\x7528\x5B89\x5168 BOT\xFF08%ls\xFF09\xFF0C\x4E0B\x6B21\x542F\x52A8\x751F\x6548\x3002"
    },
    [STR_TOOLS_BOT_OK_UASP] = {
        L"Native UASP enabled (%ls) \x2014 applies on next boot.",
        L"Natives UASP aktiv (%ls) \x2014 ab dem n\x00E4" L"chsten Start.",
        L"UASP nativo activado (%ls) \x2014 en el pr\x00F3ximo inicio.",
        L"UASP natif activ\x00E9 (%ls) \x2014 au prochain d\x00E9marrage.",
        L"UASP nativo ativado (%ls) \x2014 no pr\x00F3ximo arranque.",
        L"\x5DF2\x542F\x7528\x539F\x751F UASP\xFF08%ls\xFF09\xFF0C\x4E0B\x6B21\x542F\x52A8\x751F\x6548\x3002"
    },
    [STR_TOOLS_BOT_FAIL] = {
        L"Could not change USB mode (code %lu).",
        L"USB-Modus konnte nicht ge\x00E4ndert werden (Code %lu).",
        L"No se pudo cambiar el modo USB (c\x00F3" L"digo %lu).",
        L"Impossible de modifier le mode USB (code %lu).",
        L"N\x00E3o foi poss\x00EDvel alterar o modo USB (c\x00F3" L"digo %lu).",
        L"\x65E0\x6CD5\x66F4\x6539 USB \x6A21\x5F0F\xFF08\x4EE3\x7801 %lu\xFF09\x3002"
    },
    [STR_DIAG_HEAD] = {
        L"Share anonymous diagnostics",
        L"Anonyme Diagnosedaten teilen",
        L"Compartir diagn\x00F3sticos an\x00F3nimos",
        L"Partager des diagnostics anonymes",
        L"Partilhar diagn\x00F3sticos an\x00F3nimos",
        L"\x5171\x4EAB\x533F\x540D\x8BCA\x65AD\x6570\x636E"
    },
    [STR_DIAG_SUB] = {
        L"On by default  \x00B7  Can be changed anytime in Settings > Support",
        L"Standardm\x00E4\x00DFig aktiv  \x00B7  Jederzeit unter Einstellungen > Support \x00E4nderbar",
        L"Activado por defecto  \x00B7  Cambiable en Ajustes > Soporte",
        L"Activ\x00E9 par d\x00E9" L"faut  \x00B7  Modifiable dans Param\x00E8tres > Support",
        L"Ativado por predefini\x00E7\x00E3o  \x00B7  Alter\x00E1vel em Defini\x00E7\x00F5" L"es > Suporte",
        L"\x9ED8\x8BA4\x5F00\x542F  \x00B7  \x53EF\x968F\x65F6\x5728\x8BBE\x7F6E > \x652F\x6301\x4E2D\x66F4\x6539"
    },
    [STR_DIAG_HIGHLIGHT] = {
        L"Needed for support when something goes wrong, so we can see what happened on your console. Reports are encrypted and contain no personal data, usernames, Wi-Fi names, MAC addresses or serial numbers.",
        L"Wird f\x00FCr den Support bei Problemen gebraucht, damit wir sehen k\x00F6nnen, was auf deiner Konsole schiefl\x00E4uft. Berichte sind verschl\x00FCsselt und enthalten keine pers\x00F6nlichen Daten, Namen, WLANs, MACs oder Seriennummern.",
        L"Necesario para darte soporte si algo falla y ver qu\x00E9 ocurre en tu consola. Los informes van cifrados y sin datos personales, nombres, Wi-Fi, MAC ni n\x00FAmeros de serie.",
        L"Utile pour le support en cas de probl\x00E8me afin de voir ce qui bloque sur votre console. Les rapports sont chiffr\x00E9s et sans donn\x00E9" L"es personnelles, noms, Wi-Fi, MAC ou num\x00E9ros de s\x00E9rie.",
        L"Necess\x00E1rio para suporte se algo falhar, para vermos o que aconteceu na consola. Os relat\x00F3rios s\x00E3o encriptados e sem dados pessoais, nomes, Wi-Fi, MAC ou n\x00FAmeros de s\x00E9rie.",
        L"\x51FA\x73B0\x95EE\x9898\x65F6\x7528\x4E8E\x652F\x6301\x6392\x67E5\xFF0C\x4EE5\x4FBF\x4E86\x89E3\x4E3B\x673A\x6545\x969C\x3002\x62A5\x544A\x5168\x7A0B\x52A0\x5BC6\xFF0C\x4E0D\x542B\x4E2A\x4EBA\x4FE1\x606F\x3001\x7528\x6237\x540D\x3001Wi-Fi\x3001MAC \x6216\x5E8F\x5217\x53F7\x3002"
    },
    [STR_DIAG_BODY] = {
        L"Once the first report is received, you get a random 16-character Diagnostics ID with no personal meaning \x2014 safe to share in GitHub issues or Discord tickets. If you turn this off, you can still send a one-time report anytime under Settings > Support.",
        L"Sobald der erste Bericht ankommt, bekommst du eine zuf\x00E4llige 16-stellige Diagnose-ID ohne pers\x00F6nliche Bedeutung \x2014 die kannst du problemlos im Issue oder Ticket teilen. Auch wenn du das ausschaltest, kannst du sp\x00E4ter unter Einstellungen > Support einmalig senden.",
        L"Al recibir el primer informe obtienes un ID aleatorio de 16 caracteres sin significado personal (seguro de compartir en issues o tickets). Si lo desactivas, podr\x00E1s enviar un informe \x00FAnico en Ajustes > Soporte.",
        L"Au premier rapport re\x00E7u, un ID al\x00E9" L"atoire de 16 caract\x00E8res sans signification personnelle est cr\x00E9\x00E9 (partageable dans un issue ou ticket). M\x00EAme d\x00E9sactiv\x00E9, un envoi unique reste possible dans Param\x00E8tres > Support.",
        L"Ao receber o primeiro relat\x00F3rio, recebes um ID aleat\x00F3rio de 16 caracteres sem significado pessoal (seguro em issues ou tickets). Se desativares, podes enviar um relat\x00F3rio \x00FAnico em Defini\x00E7\x00F5" L"es > Suporte.",
        L"\x670D\x52A1\x5668\x6536\x5230\x9996\x4EFD\x62A5\x544A\x540E\x4F1A\x751F\x6210\x968F\x673A 16 \x4F4D\x8BCA\x65AD ID\xFF0C\x65E0\x4E2A\x4EBA\x542B\x4E49\xFF0C\x53EF\x5B89\x5168\x5728 Issue \x6216\x5DE5\x5355\x4E2D\x5206\x4EAB\x3002\x5173\x95ED\x540E\x4ECD\x53EF\x5728\x8BBE\x7F6E > \x652F\x6301\x4E2D\x5355\x6B21\x53D1\x9001\x3002"
    },
    [STR_DIAG_KEEP] = {
        L"Keep on",
        L"An lassen",
        L"Mantener",
        L"Garder activ\x00E9",
        L"Manter ativo",
        L"\x4FDD\x6301\x5F00\x542F"
    },
    [STR_DIAG_OFF] = {
        L"Turn off",
        L"Ausschalten",
        L"Desactivar",
        L"D\x00E9sactiver",
        L"Desativar",
        L"\x5173\x95ED"
    },
    [STR_DIAG_KEYS] = {
        L"Left / Right: Select  \x00B7  Enter: Confirm",
        L"Links / Rechts: Ausw\x00E4hlen  \x00B7  Enter: Best\x00E4tigen",
        L"Izq. / Der.: Elegir  \x00B7  Enter: Confirmar",
        L"Gauche / Droite : Choisir  \x00B7  Entr\x00E9" L"e : Confirmer",
        L"Esq. / Dir.: Selecionar  \x00B7  Enter: Confirmar",
        L"Left / Right \x9009\x62E9  \x00B7  Enter \x786E\x8BA4"
    },
    [STR_SMOOTH_HEAD] = {
        L"Use Smooth lightweight desktop shell?",
        L"Smooth Leichtgewicht-Desktop nutzen?",
        L"\x00BFUsar el escritorio ligero Smooth?",
        L"Utiliser le bureau l\x00E9ger Smooth ?",
        L"Usar o ambiente leve Smooth?",
        L"\x4F7F\x7528 Smooth \x8F7B\x91CF\x684C\x9762\x5916\x58F3\x5417\xFF1F"
    },
    [STR_SMOOTH_SUB] = {
        L"Optional RAM saver (fursonek/smooth)  \x00B7  Toggle anytime in Dashboard > Tools > Tweaks",
        L"Optionaler RAM-Sparer (fursonek/smooth)  \x00B7  Jederzeit umschaltbar in Dashboard > Tools > Tweaks",
        L"Ahorro de RAM opcional (fursonek/smooth)  \x00B7  Cambia en Panel > Herramientas > Ajustes",
        L"\x00C9" L"conomie RAM optionnelle (fursonek/smooth)  \x00B7  Dashboard > Outils > Tweaks",
        L"Poupan\x00E7" L"a de RAM opcional (fursonek/smooth)  \x00B7  Painel > Ferramentas > Tweaks",
        L"\x53EF\x9009\x5185\x5B58\x4F18\x5316 (fursonek/smooth)  \x00B7  \x53EF\x5728\x9762\x677F > \x5DE5\x5177 > Tweaks \x968F\x65F6\x5207\x6362"
    },
    [STR_SMOOTH_HIGHLIGHT] = {
        L"Replaces the heavy Windows 11 taskbar and disables Widgets/Search WebView2 bloat with a native ~25 MB Rust shell \x2014 freeing RAM for games on PS5.",
        L"Ersetzt die schwere Windows-11-Taskleiste und deaktiviert Widgets/Suche-WebView2 mit einer nativen ~25-MB-Rust-Shell \x2014 spart RAM f\x00FCr Spiele auf der PS5.",
        L"Reemplaza la barra pesada de Windows 11 y desactiva Widgets/B\x00FAsqueda WebView2 por un shell nativo en Rust (~25 MB), liberando RAM para juegos en PS5.",
        L"Remplace la barre des t\x00E2" L"ches Windows 11 et d\x00E9sactive Widgets/Recherche WebView2 par un shell Rust natif (~25 Mo), lib\x00E9rant de la RAM pour les jeux.",
        L"Substitui a barra pesada do Windows 11 e desativa Widgets/Pesquisa WebView2 por uma shell Rust nativa (~25 MB), libertando RAM para jogos na PS5.",
        L"\x7528\x7EA6 25 MB \x7684\x539F\x751F Rust \x5916\x58F3\x66FF\x4EE3 Windows 11 \x4EFB\x52A1\x680F\x5E76\x5173\x95ED\x5C0F\x7EC4\x4EF6/\x641C\x7D22 WebView2\xFF0C\x4E3A PS5 \x6E38\x620F\x91CA\x653E\x5185\x5B58\x3002"
    },
    [STR_SMOOTH_BODY] = {
        L"100% reversible: turning Smooth off in PSWloader Dashboard > Tools > Windows Tweaks immediately quits Smooth and restores the standard Windows 11 taskbar and all previous settings.\n\nChoose whether to enable Smooth on first Windows login or keep the standard Windows taskbar.",
        L"100 % umkehrbar: Wenn du Smooth in PSWloader Dashboard > Tools > Windows-Tweaks deaktivierst, wird Smooth sofort beendet und die normale Windows-11-Taskleiste samt aller vorherigen Einstellungen wiederhergestellt.\n\nW\x00E4hle, ob Smooth beim ersten Windows-Start aktiviert werden soll.",
        L"100 % reversible: al desactivar Smooth en Panel > Herramientas > Ajustes de Windows se cierra al instante y restaura la barra est\x00E1ndar y todos los ajustes previos.\n\nElige si activar Smooth al iniciar sesi\x00F3n o mantener la barra de Windows.",
        L"100 % r\x00E9versible : d\x00E9sactiver Smooth dans Dashboard > Outils > Windows Tweaks le ferme aussit\x00F4t et restaure la barre des t\x00E2" L"ches Windows 11 et tous les r\x00E9glages.\n\nChoisissez d'activer Smooth au premier d\x00E9marrage ou de garder la barre Windows.",
        L"100% revers\x00EDvel: desativar o Smooth em Painel > Ferramentas > Tweaks do Windows fecha-o de imediato e restaura a barra padr\x00E3o e todas as defini\x00E7\x00F5" L"es.\n\nEscolhe se queres ativar o Smooth no primeiro arranque ou manter a barra do Windows.",
        L"100% \x53EF\x9006\xFF1A\x5728 PSWloader \x9762\x677F > \x5DE5\x5177 > Windows Tweaks \x4E2D\x5173\x95ED Smooth \x5373\x53EF\x7ACB\x5373\x9000\x51FA\x5E76\x6062\x590D\x6807\x51C6 Windows 11 \x4EFB\x52A1\x680F\x548C\x6240\x6709\x539F\x8BBE\x7F6E\x3002\n\n\x8BF7\x9009\x62E9\x662F\x5426\x5728\x9996\x6B21\x767B\x5F55 Windows \x65F6\x542F\x7528 Smooth\x3002"
    },
    [STR_SMOOTH_ON] = {
        L"Enable Smooth (save RAM)",
        L"Smooth aktivieren (RAM sparen)",
        L"Activar Smooth (ahorrar RAM)",
        L"Activer Smooth (\x00E9" L"conomiser RAM)",
        L"Ativar Smooth (poupar RAM)",
        L"\x542F\x7528 Smooth (\x8282\x7701\x5185\x5B58)"
    },
    [STR_SMOOTH_OFF] = {
        L"Keep Windows taskbar",
        L"Windows-Taskleiste behalten",
        L"Mantener barra de Windows",
        L"Garder la barre Windows",
        L"Manter barra do Windows",
        L"\x4FDD\x7559 Windows \x4EFB\x52A1\x680F"
    },
    [STR_SMOOTH_KEYS] = {
        L"Left / Right: Select  \x00B7  Enter: Confirm",
        L"Links / Rechts: Ausw\x00E4hlen  \x00B7  Enter: Best\x00E4tigen",
        L"Izq. / Der.: Elegir  \x00B7  Enter: Confirmar",
        L"Gauche / Droite : Choisir  \x00B7  Entr\x00E9" L"e : Confirmer",
        L"Esq. / Dir.: Selecionar  \x00B7  Enter: Confirmar",
        L"Left / Right \x9009\x62E9  \x00B7  Enter \x786E\x8BA4"
    },
    [STR_TOOLS_DIAG_TITLE] = {
        L"Share anonymous diagnostics",
        L"Anonyme Diagnosedaten teilen",
        L"Compartir diagn\x00F3sticos an\x00F3nimos",
        L"Partager des diagnostics anonymes",
        L"Partilhar diagn\x00F3sticos an\x00F3nimos",
        L"\x5171\x4EAB\x533F\x540D\x8BCA\x65AD\x6570\x636E"
    },
    [STR_TOOLS_DIAG_DESC] = {
        L"Helps with support if something fails (encrypted, no personal data).",
        L"Hilft beim Support, falls Probleme auftreten (verschl\x00FCsselt, anonym).",
        L"Ayuda con el soporte si hay problemas (cifrado y an\x00F3nimo).",
        L"Aide pour le support en cas de probl\x00E8me (chiffr\x00E9 et anonyme).",
        L"Ajuda no suporte se algo falhar (encriptado e an\x00F3nimo).",
        L"\x51FA\x73B0\x95EE\x9898\x65F6\x7528\x4E8E\x652F\x6301\x6392\x67E5\xFF08\x52A0\x5BC6\x4E14\x533F\x540D\xFF09\x3002"
    },
    [STR_TOOLS_DIAG_ON] = {
        L"On",
        L"An",
        L"Activado",
        L"Activ\x00E9",
        L"Ativo",
        L"\x5DF2\x5F00\x542F"
    },
    [STR_TOOLS_DIAG_OFF] = {
        L"Off",
        L"Aus",
        L"Desactivado",
        L"D\x00E9sactiv\x00E9",
        L"Inativo",
        L"\x5DF2\x5173\x95ED"
    },
    [STR_TOOLS_ADV_TITLE] = {
        L"Advanced",
        L"Erweitert",
        L"Avanzado",
        L"Avanc\x00E9",
        L"Avan\x00E7" L"ado",
        L"\x9AD8\x7EA7"
    },
    [STR_TOOLS_ADV_HINT] = {
        L"Only needed for troubleshooting",
        L"Nur bei Problemen n\x00F6tig",
        L"Solo para resolver problemas",
        L"Uniquement en cas de probl\x00E8me",
        L"Apenas para resolu\x00E7\x00E3o de problemas",
        L"\x4EC5\x5728\x6392\x67E5\x95EE\x9898\x65F6\x4F7F\x7528"
    },
    [STR_COMPACT_WARN] = {
        L"Note available \x2014 open Details",
        L"Hinweis vorhanden \x2014 Details \x00F6" L"ffnen",
        L"Hay un aviso \x2014 abrir Detalles",
        L"Remarque disponible \x2014 voir D\x00E9tails",
        L"Aviso dispon\x00EDvel \x2014 abrir Detalhes",
        L"\x6709\x63D0\x793A \x2014 \x6253\x5F00\x8BE6\x60C5"
    },
    [STR_COMPACT_PROB] = {
        L"Check drive \x2014 open Details",
        L"Laufwerk pr\x00FC" L"fen \x2014 Details \x00F6" L"ffnen",
        L"Revisar disco \x2014 abrir Detalles",
        L"V\x00E9rifier disque \x2014 voir D\x00E9tails",
        L"Verificar disco \x2014 abrir Detalhes",
        L"\x8BF7\x68C0\x67E5\x78C1\x76D8 \x2014 \x6253\x5F00\x8BE6\x60C5"
    },
    [STR_WELCOME_HEAD] = {
        L"Welcome to PSWloader",
        L"Willkommen bei PSWloader",
        L"Bienvenido a PSWloader",
        L"Bienvenue sur PSWloader",
        L"Bem-vindo ao PSWloader",
        L"\x6B22\x8FCE\x4F7F\x7528 PSWloader"
    },
    [STR_WELCOME_SUB] = {
        L"All set \x2014 go ahead in Windows Setup.",
        L"Alles bereit \x2014 starte jetzt im Windows-Setup.",
        L"Todo listo \x2014 contin\x00FA" L"a en Windows Setup.",
        L"Tout est pr\x00EAt \x2014 lancez Windows Setup.",
        L"Tudo pronto \x2014 continua no Windows Setup.",
        L"\x5DF2\x51C6\x5907\x5C31\x7EEA \x2014 \x8BF7\x5728 Windows \x5B89\x88C5\x7A97\x53E3\x7EE7\x7EED\x3002"
    },
    [STR_NOTGT_HEAD] = {
        L"No target drive found",
        L"Kein Ziellaufwerk erkannt",
        L"No se encontr\x00F3 disco destino",
        L"Aucun disque cible d\x00E9tect\x00E9",
        L"Nenhum disco destino encontrado",
        L"\x672A\x68C0\x6D4B\x5230\x76EE\x6807\x78C1\x76D8"
    },
    [STR_NOTGT_SUB] = {
        L"Windows cannot be installed onto the install stick.",
        L"Windows kann nicht auf den Installations-Stick installiert werden.",
        L"Windows no se puede instalar en el USB instalador.",
        L"Windows ne peut pas s'installer sur la cl\x00E9 d'installation.",
        L"O Windows n\x00E3o pode ser instalado no USB instalador.",
        L"Windows \x65E0\x6CD5\x5B89\x88C5\x5230\x5B89\x88C5 U \x76D8\x4E0A\x3002"
    },
    [STR_NOTGT_BODY] = {
        L"Connect a second SSD (rear USB / Type-C or internal M.2). If it is already plugged in, unplug it briefly and plug it back in \x2014 or click Rescan. Setup continues automatically as soon as a drive is detected.",
        L"Schlie\x00DF" L"e eine zweite SSD (USB hinten / Type-C oder interne M.2) an. Steckt sie bereits dran, zieh sie kurz ab und steck sie wieder an \x2014 oder klicke auf \x201E" L"Erneut suchen\x201C. Sobald ein Laufwerk erkannt wird, geht es automatisch weiter.",
        L"Conecta un segundo SSD (USB trasero / Type-C o M.2 interno). Si ya est\x00E1 conectado, descon\x00E9" L"ctalo un momento y vuelve a conectarlo, o pulsa Volver a buscar. Continuar\x00E1 solo en cuanto se detecte.",
        L"Connectez un second SSD (USB arri\x00E8re / Type-C ou M.2 interne). S'il est d\x00E9j\x00E0 branch\x00E9, d\x00E9" L"branchez-le bri\x00E8vement puis rebranchez-le, ou cliquez sur Rechercher. L'installation reprendra automatiquement.",
        L"Liga um segundo SSD (USB traseiro / Type-C ou M.2 interno). Se j\x00E1 estiver ligado, desliga-o brevemente e volta a ligar \x2014 ou clica em Procurar novamente. Continua automaticamente ao detetar.",
        L"\x8BF7\x8FDE\x63A5\x7B2C\x4E8C\x5757 SSD\xFF08\x80CC\x9762 USB / Type-C \x6216\x5185\x7F6E M.2\xFF09\x3002\x5982\x679C\x5DF2\x63D2\x5165\xFF0C\x8BF7\x62D4\x51FA\x91CD\x63D2\x6216\x70B9\x51FB\x201C\x91CD\x65B0\x626B\x63CF\x201D\x3002\x68C0\x6D4B\x5230\x78C1\x76D8\x540E\x5C06\x81EA\x52A8\x7EE7\x7EED\x3002"
    },
    [STR_NOTGT_SCANNING] = {
        L"Scanning USB ports and drives ...",
        L"USB-Ports und Laufwerke werden neu gescannt ...",
        L"Buscando en puertos USB y discos ...",
        L"Analyse des ports USB et des disques ...",
        L"A procurar portas USB e discos ...",
        L"\x6B63\x5728\x91CD\x65B0\x626B\x63CF USB \x7AEF\x53E3\x4E0E\x78C1\x76D8 ..."
    },
    [STR_NOTGT_RESCAN] = {
        L"Rescan",
        L"Erneut suchen",
        L"Volver a buscar",
        L"Rechercher",
        L"Procurar novamente",
        L"\x91CD\x65B0\x626B\x63CF"
    },
    [STR_NOTGT_SHUTDOWN] = {
        L"Shut down",
        L"Ausschalten",
        L"Apagar",
        L"\x00C9teindre",
        L"Desligar",
        L"\x5173\x673A"
    },
    [STR_NOTGT_CONT] = {
        L"Continue anyway",
        L"Trotzdem fortfahren",
        L"Continuar igual",
        L"Continuer quand m\x00EAme",
        L"Continuar mesmo assim",
        L"\x4ECD\x7136\x7EE7\x7EED"
    },
    [STR_NOTGT_KEYS] = {
        L"Left / Right: Select  \x00B7  Enter: Confirm",
        L"Links / Rechts: Ausw\x00E4hlen  \x00B7  Enter: Best\x00E4tigen",
        L"Izq. / Der.: Elegir  \x00B7  Enter: Confirmar",
        L"Gauche / Droite : Choisir  \x00B7  Entr\x00E9" L"e : Confirmer",
        L"Esq. / Dir.: Selecionar  \x00B7  Enter: Confirmar",
        L"Left / Right \x9009\x62E9  \x00B7  Enter \x786E\x8BA4"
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
        else if (gLang == LANG_PT) swprintf(wpart, 64, L", %d MB/s escr.", wmbs);
        else if (gLang == LANG_ZH) swprintf(wpart, 64, L", \x5199\x5165 %d MB/s", wmbs);
        else                       swprintf(wpart, 64, L", %d MB/s write", wmbs);
    }

    if (!wcscmp(vcode, L"io_stall")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"Verbindung h\x00E4ngt (%ls) \x2014 Kabel oder Port pr\x00FC" L"fen.", port);
        else if (gLang == LANG_ES) swprintf(out, cap, L"Sin respuesta en %ls \x2014 revisa el cable o puerto.", port);
        else if (gLang == LANG_FR) swprintf(out, cap, L"Blocage sur %ls \x2014 v\x00E9rifiez le c\x00E2" L"ble ou le port.", port);
        else if (gLang == LANG_PT) swprintf(out, cap, L"Liga\x00E7\x00E3o bloqueada em %ls \x2014 verifica o cabo ou a porta.", port);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"%ls \x8FDE\x63A5\x5361\x987F \x2014 \x8BF7\x68C0\x67E5\x7EBF\x7F06\x6216\x7AEF\x53E3\x3002", port);
        else                       swprintf(out, cap, L"Connection stalled on %ls \x2014 check cable or port.", port);
    } else if (!wcscmp(vcode, L"fast_port_hdd")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"Festplatte (HDD) an %ls \x2014 eine SSD ist deutlich schneller.", port);
        else if (gLang == LANG_ES) swprintf(out, cap, L"Disco duro (HDD) en %ls \x2014 un SSD es mucho m\x00E1s r\x00E1pido.", port);
        else if (gLang == LANG_FR) swprintf(out, cap, L"Disque dur (HDD) sur %ls \x2014 un SSD est bien plus rapide.", port);
        else if (gLang == LANG_PT) swprintf(out, cap, L"Disco r\x00EDgido (HDD) em %ls \x2014 um SSD \x00E9 muito mais r\x00E1pido.", port);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"%ls \x8FDE\x63A5\x7684\x662F\x673A\x68B0\x786C\x76D8 \x2014 SSD \x66F4\x5FEB\x3002", port);
        else                       swprintf(out, cap, L"Hard drive (HDD) on %ls \x2014 an SSD is much faster.", port);
    } else if (!wcscmp(vcode, L"fast_port_slow_media")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"Langsames Laufwerk (%d MB/s) \x2014 %ls.", rmbs, is_inst ? L"USB-SSD ist schneller" : L"SSD empfohlen");
        else if (gLang == LANG_ES) swprintf(out, cap, L"Disco lento (%d MB/s) \x2014 se recomienda SSD.", rmbs);
        else if (gLang == LANG_FR) swprintf(out, cap, L"Disque lent (%d Mo/s) \x2014 SSD recommand\x00E9.", rmbs);
        else if (gLang == LANG_PT) swprintf(out, cap, L"Disco lento (%d MB/s) \x2014 SSD recomendado.", rmbs);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"\x78C1\x76D8\x8F83\x6162\xFF08%d MB/s\xFF09\x2014 \x5EFA\x8BAE\x4F7F\x7528 SSD\x3002", rmbs);
        else                       swprintf(out, cap, L"Slow drive (%d MB/s) \x2014 SSD recommended.", rmbs);
    } else if (!wcscmp(vcode, L"usb3_on_usb2_port")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"Steckt am langsamen USB-2.0-Port \x2014 besser hinten oder an Type-C anschlie\x00DF" L"en.");
        else if (gLang == LANG_ES) swprintf(out, cap, L"Conectado en USB 2.0 \x2014 usa un puerto trasero o Type-C.");
        else if (gLang == LANG_FR) swprintf(out, cap, L"Branch\x00E9 sur USB 2.0 \x2014 utilisez un port arri\x00E8re ou Type-C.");
        else if (gLang == LANG_PT) swprintf(out, cap, L"Ligado em USB 2.0 \x2014 usa uma porta traseira ou Type-C.");
        else if (gLang == LANG_ZH) swprintf(out, cap, L"\x63D2\x5728 USB 2.0 \x7AEF\x53E3 \x2014 \x8BF7\x6539\x63D2\x80CC\x9762\x6216 Type-C\x3002");
        else                       swprintf(out, cap, L"Plugged into a slow USB 2.0 port \x2014 use a rear port or Type-C.");
    } else if (!wcscmp(vcode, L"usb_link_slow")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"Geringere Datenrate (%d MB/s) \x2014 Kabel oder Stecker pr\x00FC" L"fen.", rmbs);
        else if (gLang == LANG_ES) swprintf(out, cap, L"Velocidad reducida (%d MB/s) \x2014 revisa el cable o reconecta.", rmbs);
        else if (gLang == LANG_FR) swprintf(out, cap, L"D\x00E9" L"bit r\x00E9" L"duit (%d Mo/s) \x2014 v\x00E9rifiez le c\x00E2" L"ble ou rebranchez.", rmbs);
        else if (gLang == LANG_PT) swprintf(out, cap, L"Taxa reduzida (%d MB/s) \x2014 verifica o cabo ou volta a ligar.", rmbs);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"\x4F20\x8F93\x901F\x7387\x8F83\x4F4E\xFF08%d MB/s\xFF09\x2014 \x8BF7\x68C0\x67E5\x7EBF\x7F06\x6216\x91CD\x65B0\x63D2\x62D4\x3002", rmbs);
        else                       swprintf(out, cap, L"Lower transfer rate (%d MB/s) \x2014 check cable or replug for full speed.", rmbs);
    } else if (!wcscmp(vcode, L"usb2_port_slow")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"Geringere Datenrate (%d MB/s) \x2014 Installation dauert etwas l\x00E4nger.", rmbs);
        else if (gLang == LANG_ES) swprintf(out, cap, L"Velocidad reducida (%d MB/s) \x2014 la instalaci\x00F3n tardar\x00E1 un poco m\x00E1s.", rmbs);
        else if (gLang == LANG_FR) swprintf(out, cap, L"D\x00E9" L"bit r\x00E9" L"duit (%d Mo/s) \x2014 l'installation sera un peu plus longue.", rmbs);
        else if (gLang == LANG_PT) swprintf(out, cap, L"Taxa reduzida (%d MB/s) \x2014 a instala\x00E7\x00E3o demora um pouco mais.", rmbs);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"\x4F20\x8F93\x901F\x7387\x8F83\x4F4E\xFF08%d MB/s\xFF09\x2014 \x5B89\x88C5\x8017\x65F6\x53EF\x80FD\x8F83\x957F\x3002", rmbs);
        else                       swprintf(out, cap, L"Lower transfer rate (%d MB/s) \x2014 install may take a bit longer.", rmbs);
    } else if (!wcscmp(vcode, L"nvme_slow")) {
        if (gLang == LANG_DE)      swprintf(out, cap, L"NVMe langsamer als erwartet (%d MB/s).", rmbs);
        else if (gLang == LANG_ES) swprintf(out, cap, L"NVMe m\x00E1s lento de lo normal (%d MB/s).", rmbs);
        else if (gLang == LANG_FR) swprintf(out, cap, L"NVMe plus lent que pr\x00E9vu (%d Mo/s).", rmbs);
        else if (gLang == LANG_PT) swprintf(out, cap, L"NVMe mais lento do que o esperado (%d MB/s).", rmbs);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"NVMe \x901F\x5EA6\x4F4E\x4E8E\x9884\x671F\xFF08%d MB/s\xFF09\x3002", rmbs);
        else                       swprintf(out, cap, L"NVMe slower than expected (%d MB/s).", rmbs);
    } else {
        if (gLang == LANG_DE)      swprintf(out, cap, L"%ls (%d MB/s%ls)", port, rmbs, wpart);
        else if (gLang == LANG_ES) swprintf(out, cap, L"%ls (%d MB/s%ls)", port, rmbs, wpart);
        else if (gLang == LANG_FR) swprintf(out, cap, L"%ls (%d Mo/s%ls)", port, rmbs, wpart);
        else if (gLang == LANG_PT) swprintf(out, cap, L"%ls (%d MB/s%ls)", port, rmbs, wpart);
        else if (gLang == LANG_ZH) swprintf(out, cap, L"%ls\xFF08%d MB/s%ls\xFF09", port, rmbs, wpart);
        else                       swprintf(out, cap, L"%ls (%d MB/s%ls)", port, rmbs, wpart);
    }
}

static void tr_port_label(const wchar_t *raw, wchar_t *out, size_t cap)
{
    if (!raw || !raw[0]) { lstrcpynW(out, L"-", (int)cap); return; }
    if (gLang == LANG_EN) { lstrcpynW(out, raw, (int)cap); return; }
    if (!_wcsicmp(raw, L"Internal M.2 NVMe")) {
        lstrcpynW(out, gLang == LANG_DE ? L"Interner M.2 NVMe" :
                       gLang == LANG_ES ? L"M.2 NVMe interno" :
                       gLang == LANG_FR ? L"M.2 NVMe interne" :
                       gLang == LANG_PT ? L"M.2 NVMe interno" : L"\x5185\x7F6E M.2 NVMe", (int)cap);
        return;
    }
    if (wcsstr(raw, L"USB 3.2") && wcsstr(raw, L"Back")) {
        lstrcpynW(out, gLang == LANG_DE ? L"USB 3.2 (10G) Hinten" :
                       gLang == LANG_ES ? L"USB 3.2 (10G) Trasero" :
                       gLang == LANG_FR ? L"USB 3.2 (10G) Arri\x00E8re" :
                       gLang == LANG_PT ? L"USB 3.2 (10G) Traseiro" : L"\x80CC\x9762 USB 3.2 (10G)", (int)cap);
        return;
    }
    if (wcsstr(raw, L"Type-C") && wcsstr(raw, L"2.0")) {
        lstrcpynW(out, gLang == LANG_DE ? L"Type-C Front (USB 2.0)" :
                       gLang == LANG_ES ? L"Type-C Frontal (USB 2.0)" :
                       gLang == LANG_FR ? L"Type-C Fa\x00E7" L"ade (USB 2.0)" :
                       gLang == LANG_PT ? L"Type-C Frontal (USB 2.0)" : L"\x524D\x7F6E Type-C (USB 2.0)", (int)cap);
        return;
    }
    if (wcsstr(raw, L"Type-C")) {
        lstrcpynW(out, gLang == LANG_DE ? L"Type-C Front (10G)" :
                       gLang == LANG_ES ? L"Type-C Frontal (10G)" :
                       gLang == LANG_FR ? L"Type-C Fa\x00E7" L"ade (10G)" :
                       gLang == LANG_PT ? L"Type-C Frontal (10G)" : L"\x524D\x7F6E Type-C (10G)", (int)cap);
        return;
    }
    if (wcsstr(raw, L"USB 2.0") && wcsstr(raw, L"Back")) {
        lstrcpynW(out, gLang == LANG_DE ? L"USB 2.0 Hinten" :
                       gLang == LANG_ES ? L"USB 2.0 Trasero" :
                       gLang == LANG_FR ? L"USB 2.0 Arri\x00E8re" :
                       gLang == LANG_PT ? L"USB 2.0 Traseiro" : L"\x80CC\x9762 USB 2.0", (int)cap);
        return;
    }
    if (wcsstr(raw, L"USB 2.0") && wcsstr(raw, L"Front")) {
        lstrcpynW(out, gLang == LANG_DE ? L"USB 2.0 Front" :
                       gLang == LANG_ES ? L"USB 2.0 Frontal" :
                       gLang == LANG_FR ? L"USB 2.0 Fa\x00E7" L"ade" :
                       gLang == LANG_PT ? L"USB 2.0 Frontal" : L"\x524D\x7F6E USB 2.0", (int)cap);
        return;
    }
    if (wcsstr(raw, L"USB Back")) {
        lstrcpynW(out, gLang == LANG_DE ? L"USB Hinten" :
                       gLang == LANG_ES ? L"USB Trasero" :
                       gLang == LANG_FR ? L"USB Arri\x00E8re" :
                       gLang == LANG_PT ? L"USB Traseiro" : L"\x80CC\x9762 USB", (int)cap);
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
    case LANG_PT: {
        FRECT(0,  0, 24, 40, RGB(0x00, 0x66, 0x00));
        FRECT(24, 0, 36, 40, RGB(0xFF, 0x00, 0x00));
        HBRUSH bgold = CreateSolidBrush(RGB(0xFF, 0xCC, 0x00));
        HPEN pgold = CreatePen(PS_SOLID, (nW * 1) / 60 > 0 ? (nW * 1) / 60 : 1, RGB(0xC9, 0x97, 0x00));
        HGDIOBJ obg = SelectObject(m, bgold), opg = SelectObject(m, pgold);
        int cx = nW * 24 / 60, cy = nH * 20 / 40, cr = nH * 9 / 40;
        Ellipse(m, cx - cr, cy - cr, cx + cr, cy + cr);
        SelectObject(m, opg); SelectObject(m, obg); DeleteObject(pgold); DeleteObject(bgold);
        FRECT(20, 15, 8, 10, RGB(0xD8, 0x00, 0x27));
        FRECT(21.5, 16.5, 5, 7, RGB(0xFF, 0xFF, 0xFF));
        FRECT(23.3, 17.6, 1.4, 1.4, RGB(0x00, 0x33, 0x99));
        FRECT(22.0, 19.3, 1.4, 1.4, RGB(0x00, 0x33, 0x99));
        FRECT(24.6, 19.3, 1.4, 1.4, RGB(0x00, 0x33, 0x99));
        FRECT(23.3, 21.0, 1.4, 1.4, RGB(0x00, 0x33, 0x99));
        break;
    }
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
