#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#define WIDTH 256
#define HEIGHT 256
#define ROUND_COUNT 320

static int fail(ID3D11Device *device, const char *operation, HRESULT hr, unsigned round)
{
    HRESULT removed = device ? ID3D11Device_GetDeviceRemovedReason(device) : S_OK;
    fprintf(stderr, "FAIL: %s round=%u hr=%08lx removed=%08lx\n", operation, round,
            (unsigned long)hr, (unsigned long)removed);
    return 1;
}

static uint32_t expected_pixel(unsigned round, unsigned x, unsigned y)
{
    uint32_t red = (round * 17u + x * 3u + y) & 0xffu;
    uint32_t green = (round * 29u + x + y * 5u) & 0xffu;
    uint32_t blue = (round * 43u + x * 7u + y * 11u) & 0xffu;
    return red | (green << 8) | (blue << 16) | 0xff000000u;
}

static int verify_pixel(const D3D11_MAPPED_SUBRESOURCE *mapped, unsigned round,
                        unsigned x, unsigned y)
{
    const uint32_t *row = (const uint32_t *)((const unsigned char *)mapped->pData +
                                             y * mapped->RowPitch);
    uint32_t expected = expected_pixel(round, x, y);
    if (row[x] == expected)
        return 1;

    fprintf(stderr,
            "FAIL: shared texture data mismatch round=%u xy=%u,%u got=%08lx expected=%08lx\n",
            round, x, y, (unsigned long)row[x], (unsigned long)expected);
    return 0;
}

int main(void)
{
    const D3D_FEATURE_LEVEL requested[] = {
        D3D_FEATURE_LEVEL_11_1,
        D3D_FEATURE_LEVEL_11_0,
    };
    ID3D11Device *producer = NULL, *consumer = NULL;
    ID3D11DeviceContext *producer_context = NULL, *consumer_context = NULL;
    ID3D11Texture2D *staging = NULL;
    D3D_FEATURE_LEVEL producer_level = 0, consumer_level = 0;
    D3D11_TEXTURE2D_DESC desc = {0}, staging_desc = {0};
    uint32_t *pixels;
    HRESULT hr;

    hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL,
                           D3D11_CREATE_DEVICE_BGRA_SUPPORT, requested,
                           ARRAYSIZE(requested), D3D11_SDK_VERSION, &producer,
                           &producer_level, &producer_context);
    if (FAILED(hr))
        return fail(NULL, "D3D11CreateDevice(producer)", hr, 0);

    hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL,
                           D3D11_CREATE_DEVICE_BGRA_SUPPORT, requested,
                           ARRAYSIZE(requested), D3D11_SDK_VERSION, &consumer,
                           &consumer_level, &consumer_context);
    if (FAILED(hr))
        return fail(producer, "D3D11CreateDevice(consumer)", hr, 0);

    desc.Width = WIDTH;
    desc.Height = HEIGHT;
    desc.MipLevels = 1;
    desc.ArraySize = 1;
    desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;

    staging_desc = desc;
    staging_desc.Usage = D3D11_USAGE_STAGING;
    staging_desc.BindFlags = 0;
    staging_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    staging_desc.MiscFlags = 0;
    hr = ID3D11Device_CreateTexture2D(consumer, &staging_desc, NULL, &staging);
    if (FAILED(hr))
        return fail(consumer, "CreateTexture2D(staging)", hr, 0);

    pixels = malloc(WIDTH * HEIGHT * sizeof(*pixels));
    if (!pixels) {
        fprintf(stderr, "FAIL: pixel allocation\n");
        return 2;
    }

    printf("producer_feature=%x consumer_feature=%x rounds=%u\n",
           producer_level, consumer_level, ROUND_COUNT);
    fflush(stdout);

    for (unsigned round = 0; round < ROUND_COUNT; ++round) {
        ID3D11Texture2D *source = NULL, *opened = NULL;
        IDXGIResource *resource = NULL;
        D3D11_SUBRESOURCE_DATA initial = {0};
        D3D11_MAPPED_SUBRESOURCE mapped = {0};
        HANDLE shared = NULL;

        for (unsigned y = 0; y < HEIGHT; ++y)
            for (unsigned x = 0; x < WIDTH; ++x)
                pixels[y * WIDTH + x] = expected_pixel(round, x, y);

        initial.pSysMem = pixels;
        initial.SysMemPitch = WIDTH * sizeof(*pixels);
        initial.SysMemSlicePitch = WIDTH * HEIGHT * sizeof(*pixels);

        hr = ID3D11Device_CreateTexture2D(producer, &desc, &initial, &source);
        if (FAILED(hr))
            return fail(producer, "CreateTexture2D(shared)", hr, round);

        hr = ID3D11Texture2D_QueryInterface(source, &IID_IDXGIResource,
                                            (void **)&resource);
        if (FAILED(hr))
            return fail(producer, "QueryInterface(IDXGIResource)", hr, round);

        hr = IDXGIResource_GetSharedHandle(resource, &shared);
        if (FAILED(hr) || !shared)
            return fail(producer, "GetSharedHandle", hr, round);

        hr = ID3D11Device_OpenSharedResource(consumer, shared,
                                             &IID_ID3D11Texture2D,
                                             (void **)&opened);
        if (FAILED(hr))
            return fail(consumer, "OpenSharedResource", hr, round);

        ID3D11DeviceContext_CopyResource(consumer_context,
                                         (ID3D11Resource *)staging,
                                         (ID3D11Resource *)opened);
        hr = ID3D11DeviceContext_Map(consumer_context,
                                     (ID3D11Resource *)staging, 0,
                                     D3D11_MAP_READ, 0, &mapped);
        if (FAILED(hr))
            return fail(consumer, "Map(staging)", hr, round);

        if (!verify_pixel(&mapped, round, 0, 0) ||
            !verify_pixel(&mapped, round, WIDTH / 2, HEIGHT / 2) ||
            !verify_pixel(&mapped, round, WIDTH - 1, HEIGHT - 1)) {
            ID3D11DeviceContext_Unmap(consumer_context,
                                      (ID3D11Resource *)staging, 0);
            return 3;
        }
        ID3D11DeviceContext_Unmap(consumer_context,
                                  (ID3D11Resource *)staging, 0);

        ID3D11Texture2D_Release(opened);
        IDXGIResource_Release(resource);
        ID3D11Texture2D_Release(source);

        if ((round + 1) % 40 == 0) {
            printf("progress=%u/%u\n", round + 1, ROUND_COUNT);
            fflush(stdout);
        }
    }

    printf("PASS: %u shared textures were initialized before cross-device use; "
           "producer_removed=%08lx consumer_removed=%08lx\n",
           ROUND_COUNT,
           (unsigned long)ID3D11Device_GetDeviceRemovedReason(producer),
           (unsigned long)ID3D11Device_GetDeviceRemovedReason(consumer));

    free(pixels);
    ID3D11Texture2D_Release(staging);
    ID3D11DeviceContext_Release(consumer_context);
    ID3D11Device_Release(consumer);
    ID3D11DeviceContext_Release(producer_context);
    ID3D11Device_Release(producer);
    return 0;
}
