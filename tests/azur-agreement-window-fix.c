#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>
#include <string.h>

struct targets
{
    HWND unity;
    HWND agreement;
    DWORD pid;
};

static BOOL class_is(HWND hwnd, const char *expected)
{
    char name[128];

    if (!GetClassNameA(hwnd, name, sizeof(name))) return FALSE;
    return !strcmp(name, expected);
}

static BOOL class_starts_with(HWND hwnd, const char *expected)
{
    char name[128];

    if (!GetClassNameA(hwnd, name, sizeof(name))) return FALSE;
    return !strncmp(name, expected, strlen(expected));
}

static BOOL CALLBACK find_unity(HWND hwnd, LPARAM parameter)
{
    struct targets *targets = (struct targets *)parameter;
    char title[128];

    if (!class_is(hwnd, "UnityWndClass")) return TRUE;
    if (!GetWindowTextA(hwnd, title, sizeof(title))) return TRUE;
    if (strcmp(title, "AzurPromilia")) return TRUE;

    targets->unity = hwnd;
    GetWindowThreadProcessId(hwnd, &targets->pid);
    return FALSE;
}

static BOOL CALLBACK find_agreement(HWND hwnd, LPARAM parameter)
{
    struct targets *targets = (struct targets *)parameter;
    DWORD pid = 0;

    if (!class_starts_with(hwnd, "Qt5152QWindowTool")) return TRUE;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid != targets->pid) return TRUE;

    targets->agreement = hwnd;
    return FALSE;
}

static void print_window(const char *label, HWND hwnd)
{
    char class_name[128] = {0};
    char title[128] = {0};
    RECT window = {0};
    RECT client = {0};
    DWORD pid = 0;

    GetClassNameA(hwnd, class_name, sizeof(class_name));
    GetWindowTextA(hwnd, title, sizeof(title));
    GetWindowRect(hwnd, &window);
    GetClientRect(hwnd, &client);
    GetWindowThreadProcessId(hwnd, &pid);

    printf("%s hwnd=%p pid=%lu class=%s title=%s style=%08llx exstyle=%08llx "
           "parent=%p owner=%p visible=%d window=%ld,%ld-%ld,%ld client=%ld,%ld-%ld,%ld\n",
           label, hwnd, (unsigned long)pid, class_name, title,
           (unsigned long long)GetWindowLongPtrA(hwnd, GWL_STYLE),
           (unsigned long long)GetWindowLongPtrA(hwnd, GWL_EXSTYLE),
           GetParent(hwnd), GetWindow(hwnd, GW_OWNER), IsWindowVisible(hwnd),
           (long)window.left, (long)window.top, (long)window.right, (long)window.bottom,
           (long)client.left, (long)client.top, (long)client.right, (long)client.bottom);
}

static BOOL update_style(HWND hwnd, int index, LONG_PTR value)
{
    LONG_PTR previous;

    SetLastError(ERROR_SUCCESS);
    previous = SetWindowLongPtrA(hwnd, index, value);
    if (!previous && GetLastError() != ERROR_SUCCESS)
    {
        fprintf(stderr, "SetWindowLongPtr failed: %lu\n", (unsigned long)GetLastError());
        return FALSE;
    }
    return TRUE;
}

static BOOL make_child(struct targets *targets, BOOL keep_layered)
{
    RECT client;
    LONG_PTR style = GetWindowLongPtrA(targets->agreement, GWL_STYLE);
    LONG_PTR exstyle = GetWindowLongPtrA(targets->agreement, GWL_EXSTYLE);
    UINT flags = SWP_FRAMECHANGED | SWP_SHOWWINDOW | SWP_NOACTIVATE;

    style = (style & ~WS_POPUP) | WS_CHILD | WS_VISIBLE;
    if (!update_style(targets->agreement, GWL_STYLE, style)) return FALSE;
    if (!keep_layered && !update_style(targets->agreement, GWL_EXSTYLE,
                                       exstyle & ~WS_EX_LAYERED)) return FALSE;
    if (SetParent(targets->agreement, targets->unity) == NULL &&
        GetLastError() != ERROR_SUCCESS)
    {
        fprintf(stderr, "SetParent failed: %lu\n", (unsigned long)GetLastError());
        return FALSE;
    }
    if (!GetClientRect(targets->unity, &client))
    {
        fprintf(stderr, "GetClientRect failed: %lu\n", (unsigned long)GetLastError());
        return FALSE;
    }
    if (!SetWindowPos(targets->agreement, HWND_TOP, 0, 0,
                      client.right - client.left, client.bottom - client.top, flags))
    {
        fprintf(stderr, "SetWindowPos failed: %lu\n", (unsigned long)GetLastError());
        return FALSE;
    }
    RedrawWindow(targets->agreement, NULL, NULL,
                 RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_UPDATENOW);
    return TRUE;
}

static BOOL restore_popup(struct targets *targets)
{
    LONG_PTR style = GetWindowLongPtrA(targets->agreement, GWL_STYLE);
    LONG_PTR exstyle = GetWindowLongPtrA(targets->agreement, GWL_EXSTYLE);

    style = (style & ~WS_CHILD) | WS_POPUP | WS_VISIBLE;
    if (!update_style(targets->agreement, GWL_STYLE, style)) return FALSE;
    if (!update_style(targets->agreement, GWL_EXSTYLE, exstyle | WS_EX_LAYERED)) return FALSE;
    return SetWindowPos(targets->agreement, HWND_TOP, 0, 0, 1920, 1080,
                        SWP_FRAMECHANGED | SWP_SHOWWINDOW | SWP_NOACTIVATE);
}

int main(int argc, char **argv)
{
    struct targets targets = {0};
    const char *mode = argc > 1 ? argv[1] : "inspect";
    BOOL ok = TRUE;

    EnumWindows(find_unity, (LPARAM)&targets);
    if (!targets.unity)
    {
        fprintf(stderr, "AzurPromilia Unity window not found\n");
        return 2;
    }
    EnumChildWindows(targets.unity, find_agreement, (LPARAM)&targets);
    if (!targets.agreement)
    {
        fprintf(stderr, "AzurPromilia agreement window not found\n");
        return 3;
    }

    print_window("before-unity", targets.unity);
    print_window("before-agreement", targets.agreement);

    if (!strcmp(mode, "inspect"))
        ok = TRUE;
    else if (!strcmp(mode, "hide"))
    {
        ShowWindow(targets.agreement, SW_HIDE);
        ok = TRUE;
    }
    else if (!strcmp(mode, "show"))
    {
        ShowWindow(targets.agreement, SW_SHOW);
        ok = TRUE;
    }
    else if (!strcmp(mode, "top"))
        ok = SetWindowPos(targets.agreement, HWND_TOPMOST, 0, 0, 0, 0,
                          SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    else if (!strcmp(mode, "notop"))
        ok = SetWindowPos(targets.agreement, HWND_NOTOPMOST, 0, 0, 0, 0,
                          SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    else if (!strcmp(mode, "child"))
        ok = make_child(&targets, TRUE);
    else if (!strcmp(mode, "child-nolayered"))
        ok = make_child(&targets, FALSE);
    else if (!strcmp(mode, "restore"))
        ok = restore_popup(&targets);
    else
    {
        fprintf(stderr, "usage: %s [inspect|hide|show|top|notop|child|child-nolayered|restore]\n", argv[0]);
        return 4;
    }

    print_window("after-unity", targets.unity);
    print_window("after-agreement", targets.agreement);
    if (!ok)
    {
        fprintf(stderr, "%s failed: %lu\n", mode, (unsigned long)GetLastError());
        return 5;
    }
    return 0;
}
