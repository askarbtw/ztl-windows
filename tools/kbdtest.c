/*
 * kbdtest: asks Windows what every key of an installed layout types.
 *
 *   kbdtest <KLID> <LayoutId hex> <keys.tsv> <out.tsv>
 *
 * It first proves that Windows loaded *our* layout and did not fall back to
 * another one: the HKL it gets back must be 0xF<LayoutId><lang>.
 * Then, for each key in keys.tsv (scan code, VK), each modifier state the .klc
 * uses and Caps Lock off and on, it calls ToUnicodeEx with flag 4 (do not change
 * the keyboard state) and writes one line:  sc vk state caps rc units
 *
 * Exit codes: 0 ok, 2 usage or I/O, 3 the layout did not load as ours,
 * 4 a scan code maps to another VK than the .klc says.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <wchar.h>

#if defined(_M_ARM64)
#define ARCH "arm64"
#elif defined(_M_X64)
#define ARCH "x64"
#elif defined(_M_IX86)
#define ARCH "x86"
#else
#define ARCH "unknown"
#endif

static const int kStates[] = { 0, 1, 2, 6, 7 };

static void set_state(BYTE *ks, int state, int caps)
{
    ZeroMemory(ks, 256);
    if (state & 1) { ks[VK_SHIFT] = 0x80; ks[VK_LSHIFT] = 0x80; }
    if (state & 2) { ks[VK_CONTROL] = 0x80; ks[VK_LCONTROL] = 0x80; }
    if (state & 4) { ks[VK_MENU] = 0x80; ks[VK_RMENU] = 0x80; }
    if (caps) ks[VK_CAPITAL] = 0x01;
}

static int in_list(HKL h, const HKL *list, int n)
{
    int i;
    for (i = 0; i < n; i++)
        if (list[i] == h) return 1;
    return 0;
}

int wmain(int argc, wchar_t **argv)
{
    HKL before[512], after[512], hkl;
    int nbefore, nafter, was_loaded, mapbad = 0, i, k;
    unsigned long layout_id, lang, want, got;
    unsigned int sc, vk;
    FILE *keys, *out;
    BYTE ks[256];
    WCHAR buf[16];

    if (argc != 5) {
        fwprintf(stderr, L"usage: kbdtest <KLID> <LayoutId hex> <keys.tsv> <out.tsv>\n");
        return 2;
    }
    layout_id = wcstoul(argv[2], NULL, 16);
    lang = wcstoul(argv[1], NULL, 16) & 0xFFFF;
    want = ((0xF000UL | layout_id) << 16) | lang;

    if (_wfopen_s(&keys, argv[3], L"r") || _wfopen_s(&out, argv[4], L"w")) {
        fwprintf(stderr, L"kbdtest: cannot open %ls or %ls\n", argv[3], argv[4]);
        return 2;
    }

    nbefore = GetKeyboardLayoutList(512, before);
    hkl = LoadKeyboardLayoutW(argv[1], KLF_NOTELLSHELL);
    nafter = GetKeyboardLayoutList(512, after);
    got = (unsigned long)(ULONG_PTR)hkl;
    was_loaded = in_list(hkl, before, nbefore);

    fprintf(out, "# kbdtest arch=%s klid=%ls hkl=%08lx want=%08lx already_loaded=%d in_list=%d layouts=%d\n",
            ARCH, argv[1], got, want, was_loaded, in_list(hkl, after, nafter), nafter);
    /* got == want proves it is our layout; the list membership is only logged above. */
    if (hkl == NULL || got != want) {
        fprintf(out, "# FAIL: Windows did not load this layout (got %08lx, want %08lx)\n", got, want);
        fclose(out);
        fprintf(stderr, "kbdtest %s: layout not loaded as ours (got %08lx, want %08lx)\n", ARCH, got, want);
        return 3;
    }

    while (fscanf_s(keys, "%x %x", &sc, &vk) == 2) {
        UINT mapped = MapVirtualKeyExW(sc, MAPVK_VSC_TO_VK, hkl);
        if (mapped != vk && sc != 0x53) {  /* 0x53 is DELETE until the numpad turns it into DECIMAL */
            fprintf(out, "# SCANMAP sc=%02x maps to vk=%02x, .klc says %02x\n", sc, mapped, vk);
            mapbad = 1;
        }
        for (i = 0; i < (int)(sizeof(kStates) / sizeof(kStates[0])); i++) {
            int caps;
            for (caps = 0; caps <= 1; caps++) {
                int rc;
                set_state(ks, kStates[i], caps);
                ZeroMemory(buf, sizeof(buf));
                rc = ToUnicodeEx(vk, sc, ks, buf, 16, 4, hkl);
                fprintf(out, "%02x\t%02x\t%d\t%d\t%d\t", sc, vk, kStates[i], caps, rc);
                if (rc > 0) {
                    for (k = 0; k < rc && k < 16; k++)
                        fprintf(out, k ? " %04x" : "%04x", (unsigned)buf[k]);
                } else {
                    fprintf(out, "-");
                }
                fprintf(out, "\n");
            }
        }
    }
    fclose(keys);
    fclose(out);

    /* Leave the session as we found it, so a later uninstall is not blocked by us. */
    if (!was_loaded)
        UnloadKeyboardLayout(hkl);
    return mapbad ? 4 : 0;
}
