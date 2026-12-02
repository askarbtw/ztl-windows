/*
 * kbddump: reads a built layout DLL's tables back, in the format of tables.tsv.
 *
 *   kbddump <layout.dll> <keys.tsv> <out.tsv>     tables (process arch must match the DLL)
 *   kbddump --string <layout.dll> <out.txt>       resource string 1000, as UTF-8
 *
 * Build it with -DBUILD_WOW6432 to read the WOW64 DLL: kbd.h then gives the
 * tables the same 64-bit pointers the DLL was built with.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <kbd.h>
#include <stdio.h>
#include <wchar.h>

typedef PKBDTABLES (*KbdLayerDescriptorFn)(VOID);

static void cell(FILE *out, WCHAR c)
{
    if (c == WCH_NONE) fprintf(out, " none");
    else if (c == WCH_LGTR) fprintf(out, " lgtr");
    else fprintf(out, " %04x", (unsigned)c);
}

static int dump_string(const wchar_t *dll, const wchar_t *path)
{
    WCHAR text[256];
    char utf8[1024];
    FILE *out;
    int n;
    HMODULE h = LoadLibraryExW(dll, NULL, LOAD_LIBRARY_AS_DATAFILE | LOAD_LIBRARY_AS_IMAGE_RESOURCE);
    if (!h) { fwprintf(stderr, L"kbddump: cannot load %ls (%lu)\n", dll, GetLastError()); return 2; }
    n = LoadStringW(h, 1000, text, 256);
    if (n <= 0) { fwprintf(stderr, L"kbddump: no string 1000 in %ls\n", dll); return 3; }
    n = WideCharToMultiByte(CP_UTF8, 0, text, n, utf8, sizeof(utf8) - 1, NULL, NULL);
    utf8[n] = 0;
    if (_wfopen_s(&out, path, L"wb")) return 2;
    fprintf(out, "%s\n", utf8);
    fclose(out);
    return 0;
}

int wmain(int argc, wchar_t **argv)
{
    HMODULE h;
    KbdLayerDescriptorFn fn;
    PKBDTABLES t;
    PVK_TO_WCHAR_TABLE table;
    FILE *keys, *out;
    unsigned int sc, vk, i, j;

    if (argc == 4 && wcscmp(argv[1], L"--string") == 0)
        return dump_string(argv[2], argv[3]);
    if (argc != 4) {
        fwprintf(stderr, L"usage: kbddump <layout.dll> <keys.tsv> <out.tsv>\n"
                         L"       kbddump --string <layout.dll> <out.txt>\n");
        return 2;
    }
    h = LoadLibraryExW(argv[1], NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
    if (!h) { fwprintf(stderr, L"kbddump: cannot load %ls (%lu)\n", argv[1], GetLastError()); return 2; }
    fn = (KbdLayerDescriptorFn)GetProcAddress(h, "KbdLayerDescriptor");
    if (!fn) { fwprintf(stderr, L"kbddump: no KbdLayerDescriptor export\n"); return 2; }
    t = fn();
    if (_wfopen_s(&keys, argv[2], L"r") || _wfopen_s(&out, argv[3], L"w")) return 2;

    fprintf(out, "# kbddump %ls\n", argv[1]);
    fprintf(out, "flags %08lx\n", (unsigned long)t->fLocaleFlags);

    fprintf(out, "mods %u", (unsigned)t->pCharModifiers->wMaxModBits);
    for (i = 0; i <= t->pCharModifiers->wMaxModBits; i++) {
        BYTE m = t->pCharModifiers->ModNumber[i];
        if (m == SHFT_INVALID) fprintf(out, " x");
        else fprintf(out, " %u", (unsigned)m);
    }
    fprintf(out, "\n");

    for (table = t->pVkToWcharTable; table->pVkToWchars; table++) {
        BYTE *row = (BYTE *)table->pVkToWchars;
        for (; ((PVK_TO_WCHARS1)row)->VirtualKey; row += table->cbSize) {
            PVK_TO_WCHARS1 r = (PVK_TO_WCHARS1)row;
            fprintf(out, "vk %u %02x %u", (unsigned)table->nModifications,
                    (unsigned)r->VirtualKey, (unsigned)r->Attributes);
            for (j = 0; j < table->nModifications; j++)
                cell(out, r->wch[j]);
            fprintf(out, "\n");
        }
    }

    if (t->pLigature) {
        BYTE *row = (BYTE *)t->pLigature;
        fprintf(out, "lgmax %u\n", (unsigned)t->nLgMax);
        for (; ((PLIGATURE1)row)->VirtualKey; row += t->cbLgEntry) {
            PLIGATURE1 l = (PLIGATURE1)row;
            fprintf(out, "lig %02x %u", (unsigned)l->VirtualKey, (unsigned)l->ModificationNumber);
            for (j = 0; j < t->nLgMax; j++)
                fprintf(out, " %04x", (unsigned)l->wch[j]);
            fprintf(out, "\n");
        }
    }

    while (fscanf_s(keys, "%x %x", &sc, &vk) == 2) {
        if (sc == 0x53) continue;  /* numpad decimal: ausVK holds DELETE */
        if (sc >= t->bMaxVSCtoVK) fprintf(out, "sc %02x out-of-range\n", sc);
        else fprintf(out, "sc %02x %02x\n", sc, (unsigned)(t->pusVSCtoVK[sc] & 0xFF));
    }
    fclose(keys);
    fclose(out);
    return 0;
}
