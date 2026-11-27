#include <windows.h>

typedef void (__cdecl *purecall_function)(void);
typedef int (__cdecl *set_error_mode_function)(int);

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, wchar_t *command_line, int show)
{
    HMODULE ucrtbase = LoadLibraryW(L"ucrtbase.dll");
    purecall_function purecall;
    set_error_mode_function set_error_mode;

    if (!ucrtbase) return 2;
    purecall = (purecall_function)GetProcAddress(ucrtbase, "_purecall");
    if (!purecall) return 3;
    set_error_mode = (set_error_mode_function)GetProcAddress(ucrtbase, "_set_error_mode");
    if (!set_error_mode) return 5;
    set_error_mode(1);
    purecall();
    return 4;
}
