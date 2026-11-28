#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <sddl.h>
#include <stdio.h>

typedef HRESULT (WINAPI *derive_sid_fn)(PCWSTR, PSID *);

static int check_hresult(const char *name, HRESULT actual, HRESULT expected)
{
    if (actual == expected) return 0;
    fprintf(stderr, "%s: expected %#lx, got %#lx\n", name,
            (unsigned long)expected, (unsigned long)actual);
    return 1;
}

int main(void)
{
    static const WCHAR app_name[] = L"Microsoft.MicrosoftEdge_8wekyb3d8bbwe";
    static const WCHAR lower_name[] = L"microsoft.microsoftedge_8wekyb3d8bbwe";
    static const WCHAR expected[] =
        L"S-1-15-2-3624051433-2125758914-1423191267-1740899205-1073925389-3782572162-737981194";
    derive_sid_fn derive_sid;
    HMODULE userenv;
    PSID sid = NULL, lower_sid = NULL;
    WCHAR *sid_string = NULL;
    HRESULT hr;
    int failed = 0;

    userenv = LoadLibraryW(L"userenv.dll");
    if (!userenv)
    {
        fprintf(stderr, "LoadLibraryW(userenv.dll) failed: %lu\n", GetLastError());
        return 1;
    }

    derive_sid = (derive_sid_fn)GetProcAddress(userenv,
        "DeriveAppContainerSidFromAppContainerName");
    if (!derive_sid)
    {
        fprintf(stderr, "missing DeriveAppContainerSidFromAppContainerName export\n");
        return 1;
    }

    hr = derive_sid(app_name, &sid);
    failed |= check_hresult("known name", hr, S_OK);
    if (!sid || !ConvertSidToStringSidW(sid, &sid_string))
    {
        fprintf(stderr, "failed to format derived SID: %lu\n", GetLastError());
        failed = 1;
    }
    else if (lstrcmpW(sid_string, expected))
    {
        fwprintf(stderr, L"unexpected SID: %ls\n", sid_string);
        failed = 1;
    }

    hr = derive_sid(lower_name, &lower_sid);
    failed |= check_hresult("lowercase name", hr, S_OK);
    if (!sid || !lower_sid || !EqualSid(sid, lower_sid))
    {
        fprintf(stderr, "case-insensitive derivation mismatch\n");
        failed = 1;
    }

    hr = derive_sid(NULL, &lower_sid);
    failed |= check_hresult("null name", hr, E_INVALIDARG);
    hr = derive_sid(app_name, NULL);
    failed |= check_hresult("null output", hr, E_INVALIDARG);

    if (sid_string) LocalFree(sid_string);
    if (sid) FreeSid(sid);
    if (lower_sid) FreeSid(lower_sid);
    FreeLibrary(userenv);

    if (failed) return 1;
    puts("PASS: userenv AppContainer SID derivation");
    return 0;
}
