#define WIN32_LEAN_AND_MEAN
#include <windows.h>

static const char marker_path[] = "C:\\windows\\temp\\azur-graceful-quit-marker.txt";

static void append_marker(const char *text)
{
    DWORD written;
    HANDLE file = CreateFileA(marker_path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                              NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);

    if (file == INVALID_HANDLE_VALUE) return;
    WriteFile(file, text, lstrlenA(text), &written, NULL);
    CloseHandle(file);
}

static LRESULT CALLBACK window_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam)
{
    switch (message)
    {
    case WM_SYSCOMMAND:
        if ((wparam & 0xfff0) == SC_CLOSE) append_marker("SC_CLOSE\r\n");
        break;
    case WM_CLOSE:
        append_marker("WM_CLOSE\r\n");
        DestroyWindow(hwnd);
        return 0;
    case WM_QUERYENDSESSION:
        append_marker("WM_QUERYENDSESSION\r\n");
        return TRUE;
    case WM_ENDSESSION:
        append_marker("WM_ENDSESSION\r\n");
        return 0;
    case WM_TIMER:
        append_marker("TIMEOUT\r\n");
        DestroyWindow(hwnd);
        return 0;
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, message, wparam, lparam);
}

int main(void)
{
    WNDCLASSA window_class = {0};
    HINSTANCE instance = GetModuleHandleA(NULL);
    HWND window;
    MSG message;

    DeleteFileA(marker_path);
    window_class.lpfnWndProc = window_proc;
    window_class.hInstance = instance;
    window_class.hCursor = LoadCursorA(NULL, IDC_ARROW);
    window_class.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    window_class.lpszClassName = "AzurGracefulQuitTest";
    if (!RegisterClassA(&window_class)) return 2;

    window = CreateWindowExA(0, window_class.lpszClassName, "AZUR_GRACEFUL_QUIT_TEST",
                             WS_OVERLAPPEDWINDOW | WS_VISIBLE, 180, 180, 640, 360,
                             NULL, NULL, instance, NULL);
    if (!window) return 3;

    SetTimer(window, 1, 30000, NULL);
    while (GetMessageA(&message, NULL, 0, 0) > 0)
    {
        TranslateMessage(&message);
        DispatchMessageA(&message);
    }
    return 0;
}
