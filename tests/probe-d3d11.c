#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <stdio.h>

int main(void)
{
    HWND window = CreateWindowExW(0, L"STATIC", L"Azur Promilia Mac Lab D3D11 test",
                                 WS_OVERLAPPEDWINDOW | WS_VISIBLE, 100, 100, 800, 600,
                                 NULL, NULL, GetModuleHandleW(NULL), NULL);
    DXGI_SWAP_CHAIN_DESC desc = {0};
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *context = NULL;
    IDXGISwapChain *swapchain = NULL;
    ID3D11Texture2D *buffer = NULL;
    ID3D11RenderTargetView *target = NULL;
    ID3D11VertexShader *vs = NULL;
    ID3D11PixelShader *ps = NULL;
    ID3DBlob *vs_code = NULL, *ps_code = NULL, *errors = NULL;
    const char shader[] =
        "float4 VS(uint id:SV_VertexID):SV_POSITION {"
        "float2 p[3]={float2(0,0.7),float2(0.7,-0.7),float2(-0.7,-0.7)};"
        "return float4(p[id],0,1); }"
        "float4 PS():SV_TARGET { return float4(1,0.6,0.1,1); }";
    D3D_FEATURE_LEVEL level;
    HRESULT hr;
    MSG msg;
    if (!window) return 1;
    desc.BufferDesc.Width = 800;
    desc.BufferDesc.Height = 600;
    desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.OutputWindow = window;
    desc.Windowed = TRUE;
    desc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    hr = D3D11CreateDeviceAndSwapChain(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL,
             D3D11_CREATE_DEVICE_BGRA_SUPPORT, NULL, 0, D3D11_SDK_VERSION,
             &desc, &swapchain, &device, &level, &context);
    printf("CreateDeviceAndSwapChain=%08lx feature=%x\n", (unsigned long)hr, level);
    fflush(stdout);
    if (FAILED(hr)) return 2;
    hr = IDXGISwapChain_GetBuffer(swapchain, 0, &IID_ID3D11Texture2D, (void **)&buffer);
    if (SUCCEEDED(hr)) hr = ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)buffer, NULL, &target);
    if (FAILED(hr)) return 3;
    hr = D3DCompile(shader, sizeof(shader)-1, NULL, NULL, NULL, "VS", "vs_5_0", 0, 0, &vs_code, &errors);
    if (errors) { ID3D10Blob_Release(errors); errors = NULL; }
    if (FAILED(hr)) { printf("compile VS=%08lx\n", (unsigned long)hr); return 5; }
    hr = D3DCompile(shader, sizeof(shader)-1, NULL, NULL, NULL, "PS", "ps_5_0", 0, 0, &ps_code, &errors);
    if (errors) ID3D10Blob_Release(errors);
    if (FAILED(hr)) return 6;
    hr = ID3D11Device_CreateVertexShader(device, ID3D10Blob_GetBufferPointer(vs_code), ID3D10Blob_GetBufferSize(vs_code), NULL, &vs);
    if (SUCCEEDED(hr)) hr = ID3D11Device_CreatePixelShader(device, ID3D10Blob_GetBufferPointer(ps_code), ID3D10Blob_GetBufferSize(ps_code), NULL, &ps);
    if (FAILED(hr)) return 7;
    D3D11_VIEWPORT viewport = {0, 0, 800, 600, 0, 1};
    ID3D11DeviceContext_RSSetViewports(context, 1, &viewport);
    ID3D11DeviceContext_OMSetRenderTargets(context, 1, &target, NULL);
    ID3D11DeviceContext_IASetPrimitiveTopology(context, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ID3D11DeviceContext_VSSetShader(context, vs, NULL, 0);
    ID3D11DeviceContext_PSSetShader(context, ps, NULL, 0);
    for (unsigned i = 0; i < 180; ++i)
    {
        if (i == 60) SetWindowPos(window, NULL, 0, 0, 960, 720, SWP_NOMOVE | SWP_NOZORDER);
        if (i == 120) SetWindowPos(window, NULL, 0, 0, 800, 600, SWP_NOMOVE | SWP_NOZORDER);
        const FLOAT color[4] = {0.03f, 0.24f, 0.35f + i / 600.0f, 1};
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE))
        { TranslateMessage(&msg); DispatchMessageW(&msg); }
        ID3D11DeviceContext_ClearRenderTargetView(context, target, color);
        ID3D11DeviceContext_Draw(context, 3, 0);
        if (i == 0)
        {
            ID3D11Texture2D *staging = NULL;
            D3D11_TEXTURE2D_DESC read_desc;
            D3D11_MAPPED_SUBRESOURCE mapped;
            ID3D11Texture2D_GetDesc(buffer, &read_desc);
            read_desc.Usage = D3D11_USAGE_STAGING;
            read_desc.BindFlags = read_desc.MiscFlags = 0;
            read_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
            hr = ID3D11Device_CreateTexture2D(device, &read_desc, NULL, &staging);
            if (FAILED(hr)) return 8;
            ID3D11DeviceContext_CopyResource(context, (ID3D11Resource *)staging, (ID3D11Resource *)buffer);
            hr = ID3D11DeviceContext_Map(context, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &mapped);
            if (FAILED(hr)) return 9;
            const unsigned char *pixel = (const unsigned char *)mapped.pData + 300 * mapped.RowPitch + 400 * 4;
            printf("center pixel=%u,%u,%u,%u\n", pixel[0], pixel[1], pixel[2], pixel[3]);
            BOOL correct = pixel[0] > 250 && pixel[1] >= 150 && pixel[1] <= 156 && pixel[2] < 30;
            ID3D11DeviceContext_Unmap(context, (ID3D11Resource *)staging, 0);
            ID3D11Texture2D_Release(staging);
            if (!correct) return 10;
        }
        hr = IDXGISwapChain_Present(swapchain, 1, 0);
        if (FAILED(hr)) { printf("Present=%08lx\n", (unsigned long)hr); return 4; }
    }
    printf("PASS: shader triangle, 180 frames presented; removed_reason=%08lx\n",
           (unsigned long)ID3D11Device_GetDeviceRemovedReason(device));
    ID3D11RenderTargetView_Release(target);
    ID3D11VertexShader_Release(vs);
    ID3D11PixelShader_Release(ps);
    ID3D10Blob_Release(vs_code);
    ID3D10Blob_Release(ps_code);
    ID3D11Texture2D_Release(buffer);
    IDXGISwapChain_Release(swapchain);
    ID3D11DeviceContext_Release(context);
    ID3D11Device_Release(device);
    DestroyWindow(window);
    return 0;
}
