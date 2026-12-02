/*
 * ztlsetup: the per-user half of the installer. The installer starts it as the
 * person who ran the installer (Inno's ExecAsOriginalUser), so the keyboard lands
 * in that person's list, not in the elevating admin's.
 *
 *   ztlsetup install   <KLID> [log]          add the layout under its language
 *   ztlsetup uninstall <KLID> [log] [SID]    take it out of this person's keyboards
 *
 * It uses Windows' own function, InstallLayoutOrTip, and never rewrites the
 * language list. Measured on GitHub's machines (DESIGN.md): when Kazakh
 * is absent, install adds it with Tork Latin as its only keyboard, and removal
 * takes the language out again only while no other keyboard stands under it. That
 * is the uninstall rule we want, so ztlsetup never removes a language itself. It
 * records under HKCU\Software\ZTL\Keyboard whether the language was absent before,
 * and only logs it, so a log shows what the installer added.
 * Install prints "ztlsetup: user <SID>", which the installer keeps; uninstall,
 * given that SID, refuses to touch another person's keyboards (exit 3), since an
 * uninstall elevated by a different admin runs as that admin.
 *
 * Exit codes: 0 ok, 1 Windows refused, 2 usage, 3 not the person who installed.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <sddl.h>
#include <stdio.h>
#include <stdarg.h>
#include <wchar.h>

#pragma comment(lib, "advapi32.lib")

#define ILOT_UNINSTALL 0x00000001

typedef BOOL (CALLBACK *InstallLayoutOrTipFn)(LPCWSTR psz, DWORD dwFlags);

static const wchar_t kZtlKey[] = L"Software\\ZTL\\Keyboard";
static const wchar_t kProfile[] = L"Control Panel\\International\\User Profile";
static FILE *g_log;

static void say(const wchar_t *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    vfwprintf(stdout, fmt, ap);
    va_end(ap);
    if (g_log) {
        va_start(ap, fmt);
        vfwprintf(g_log, fmt, ap);
        va_end(ap);
        fflush(g_log);
    }
}

/* The SID of the user this process runs as, or "" if it cannot be read. */
static void current_sid(wchar_t *out, size_t size)
{
    HANDLE token;
    BYTE buf[256];
    DWORD len;
    LPWSTR s;
    out[0] = 0;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return;
    if (GetTokenInformation(token, TokenUser, buf, sizeof(buf), &len) &&
        ConvertSidToStringSidW(((TOKEN_USER *)buf)->User.Sid, &s)) {
        wcsncpy_s(out, size, s, _TRUNCATE);
        LocalFree(s);
    }
    CloseHandle(token);
}

/* Does this person's language list hold the language with this LANGID? Windows 8+
 * keeps one subkey per language under User Profile, whose values name the input
 * profiles as "<langid>:<klid>". Fills `tag` with the language's subkey name. */
static int language_present(unsigned lang, wchar_t *tag, DWORD tagsize)
{
    HKEY root, sub;
    wchar_t name[128], value[128];
    DWORD i, j, n, vn;
    wchar_t prefix[8];
    int found = 0;

    swprintf_s(prefix, 8, L"%04X:", lang);
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kProfile, 0, KEY_READ, &root) != ERROR_SUCCESS)
        return 0;
    for (i = 0; !found; i++) {
        n = 128;
        if (RegEnumKeyExW(root, i, name, &n, NULL, NULL, NULL, NULL) != ERROR_SUCCESS) break;
        if (RegOpenKeyExW(root, name, 0, KEY_READ, &sub) != ERROR_SUCCESS) continue;
        for (j = 0; ; j++) {
            vn = 128;
            if (RegEnumValueW(sub, j, value, &vn, NULL, NULL, NULL, NULL) != ERROR_SUCCESS) break;
            if (_wcsnicmp(value, prefix, 5) == 0) {
                found = 1;
                if (tag) wcsncpy_s(tag, tagsize, name, _TRUNCATE);
                break;
            }
        }
        RegCloseKey(sub);
    }
    RegCloseKey(root);
    return found;
}

int wmain(int argc, wchar_t **argv)
{
    wchar_t profile[32], tag[128] = L"", sid[200];
    unsigned long klid;
    unsigned lang;
    HMODULE input;
    InstallLayoutOrTipFn ilot;
    HKEY key;
    DWORD added = 0, size = sizeof(added);
    int install, present;
    BOOL ok;

    if (argc < 3 || argc > 5 || (wcscmp(argv[1], L"install") && wcscmp(argv[1], L"uninstall"))) {
        fwprintf(stderr, L"usage: ztlsetup install <KLID> [log] | uninstall <KLID> [log] [SID]\n");
        return 2;
    }
    if (argc >= 4 && argv[3][0])
        _wfopen_s(&g_log, argv[3], L"w");
    install = wcscmp(argv[1], L"install") == 0;
    klid = wcstoul(argv[2], NULL, 16);
    lang = (unsigned)(klid & 0xFFFF);
    swprintf_s(profile, 32, L"%04X:%08lX", lang, klid);
    current_sid(sid, 200);
    say(L"ztlsetup: user %ls\n", sid);

    if (!install && argc == 5 && argv[4][0] && _wcsicmp(argv[4], sid) != 0) {
        say(L"ztlsetup: installed for %ls, not for this user; their keyboards are left alone\n", argv[4]);
        return 3;
    }

    input = LoadLibraryExW(L"input.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    ilot = input ? (InstallLayoutOrTipFn)GetProcAddress(input, "InstallLayoutOrTip") : NULL;
    if (!ilot) {
        say(L"ztlsetup: InstallLayoutOrTip not found (%lu)\n", GetLastError());
        return 1;
    }

    present = language_present(lang, tag, 128);
    say(L"ztlsetup: %ls %ls; language %04X %ls before\n", argv[1], profile, lang,
        present ? L"present" : L"absent");

    if (install) {
        ok = ilot(profile, 0);
        if (ok && !present && RegCreateKeyExW(HKEY_CURRENT_USER, kZtlKey, 0, NULL, 0,
                                              KEY_WRITE, NULL, &key, NULL) == ERROR_SUCCESS) {
            added = 1;
            RegSetValueExW(key, L"AddedLanguage", 0, REG_DWORD, (const BYTE *)&added, sizeof(added));
            RegCloseKey(key);
        }
    } else {
        ok = ilot(profile, ILOT_UNINSTALL);
        if (RegOpenKeyExW(HKEY_CURRENT_USER, kZtlKey, 0, KEY_READ, &key) == ERROR_SUCCESS) {
            RegQueryValueExW(key, L"AddedLanguage", NULL, NULL, (BYTE *)&added, &size);
            RegCloseKey(key);
        }
        RegDeleteTreeW(HKEY_CURRENT_USER, kZtlKey);
        RegDeleteKeyW(HKEY_CURRENT_USER, L"Software\\ZTL");
    }

    present = language_present(lang, tag, 128);
    say(L"ztlsetup: InstallLayoutOrTip %ls; language %04X %ls after%ls%ls; added by us: %lu\n",
        ok ? L"succeeded" : L"failed", lang, present ? L"present" : L"absent",
        present ? L" as " : L"", present ? tag : L"", added);
    if (g_log) fclose(g_log);
    return ok ? 0 : 1;
}
