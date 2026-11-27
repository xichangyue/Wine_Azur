#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>

static HWND popup;
static HDC bitmap_dc;
static HBITMAP bitmap;
static void *pixels;

static void paint_popup(void)
{
    POINT destination = {220, 180};
    POINT source = {0, 0};
    SIZE size = {420, 240};
    BLENDFUNCTION blend = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    unsigned int *pixel = pixels;
    unsigned int x, y;

    for (y = 0; y < (unsigned int)size.cy; ++y)
        for (x = 0; x < (unsigned int)size.cx; ++x)
            *pixel++ = (x < 20 || y < 20 || x >= 400 || y >= 220) ? 0xffff4040 : 0xff40c060;

    if (!UpdateLayeredWindow(popup, NULL, &destination, &size, bitmap_dc,
                             &source, 0, &blend, ULW_ALPHA))
        fprintf(stderr, "UpdateLayeredWindow failed: %lu\n", (unsigned long)GetLastError());
}

static LRESULT CALLBACK window_proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam)
{
    if (message == WM_DESTROY)
    {
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, message, wparam, lparam);
}

int main(void)
{
    WNDCLASSA unity_class = {0};
    WNDCLASSA qt_class = {0};
    BITMAPINFO bitmap_info = {0};
    HINSTANCE instance = GetModuleHandleA(NULL);
    HWND unity;
    HWND old_parent;
    MSG message;

    unity_class.lpfnWndProc = window_proc;
    unity_class.hInstance = instance;
    unity_class.hbrBackground = (HBRUSH)GetStockObject(BLACK_BRUSH);
    unity_class.lpszClassName = "UnityWndClass";
    qt_class = unity_class;
    qt_class.lpszClassName = "Qt5152QWindowToolSaveBits";
    if (!RegisterClassA(&unity_class) || !RegisterClassA(&qt_class)) return 2;

    unity = CreateWindowExA(WS_EX_NOACTIVATE, unity_class.lpszClassName, "AZUR_POPUP_TEST_PARENT",
                            WS_OVERLAPPEDWINDOW | WS_VISIBLE, 120, 120, 640, 400,
                            NULL, NULL, instance, NULL);
    popup = CreateWindowExA(WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
                            qt_class.lpszClassName,
                            "AZUR_POPUP_TEST_POPUP", WS_POPUP | WS_VISIBLE,
                            220, 180, 420, 240, NULL, NULL, instance, NULL);
    if (!unity || !popup) return 3;

    bitmap_info.bmiHeader.biSize = sizeof(bitmap_info.bmiHeader);
    bitmap_info.bmiHeader.biWidth = 420;
    bitmap_info.bmiHeader.biHeight = -240;
    bitmap_info.bmiHeader.biPlanes = 1;
    bitmap_info.bmiHeader.biBitCount = 32;
    bitmap_info.bmiHeader.biCompression = BI_RGB;
    bitmap_dc = CreateCompatibleDC(NULL);
    bitmap = CreateDIBSection(bitmap_dc, &bitmap_info, DIB_RGB_COLORS, &pixels, NULL, 0);
    if (!bitmap_dc || !bitmap || !pixels) return 4;
    SelectObject(bitmap_dc, bitmap);
    paint_popup();

    Sleep(500);
    SetLastError(ERROR_SUCCESS);
    old_parent = SetParent(popup, unity);
    printf("parent=%p popup=%p old_parent=%p error=%lu style=%08lx exstyle=%08lx\n",
           unity, popup, old_parent, (unsigned long)GetLastError(),
           (unsigned long)GetWindowLongA(popup, GWL_STYLE),
           (unsigned long)GetWindowLongA(popup, GWL_EXSTYLE));
    fflush(stdout);
    paint_popup();
    Sleep(500);
    SetWindowPos(unity, HWND_TOP, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);

    SetTimer(unity, 1, 8000, NULL);
    while (GetMessageA(&message, NULL, 0, 0) > 0)
    {
        if (message.message == WM_TIMER)
        {
            DestroyWindow(popup);
            DestroyWindow(unity);
            continue;
        }
        TranslateMessage(&message);
        DispatchMessageA(&message);
    }
    DeleteObject(bitmap);
    DeleteDC(bitmap_dc);
    return 0;
}
