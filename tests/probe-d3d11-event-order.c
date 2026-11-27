#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <stdio.h>

#define BATCH_SIZE 32
#define ROUND_COUNT 80

static int fail(ID3D11Device *device, const char *operation, HRESULT hr)
{
    HRESULT removed = device ? ID3D11Device_GetDeviceRemovedReason(device) : S_OK;
    fprintf(stderr, "FAIL: %s hr=%08lx removed=%08lx\n", operation,
            (unsigned long)hr, (unsigned long)removed);
    return 1;
}

int main(void)
{
    const D3D_FEATURE_LEVEL requested[] = {
        D3D_FEATURE_LEVEL_11_1,
        D3D_FEATURE_LEVEL_11_0,
    };
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *context = NULL;
    D3D_FEATURE_LEVEL selected = 0;
    HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL,
                                   D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                   requested, ARRAYSIZE(requested),
                                   D3D11_SDK_VERSION, &device, &selected, &context);
    if (FAILED(hr))
        return fail(NULL, "D3D11CreateDevice", hr);

    printf("D3D11CreateDevice=%08lx feature=%x\n", (unsigned long)hr, selected);
    fflush(stdout);

    const D3D11_QUERY_DESC timestamp_desc = { D3D11_QUERY_TIMESTAMP, 0 };
    const D3D11_QUERY_DESC event_desc = { D3D11_QUERY_EVENT, 0 };
    unsigned completed = 0;

    for (unsigned round = 0; round < ROUND_COUNT; ++round)
    {
        ID3D11Query *timestamps[BATCH_SIZE] = {0};
        ID3D11Query *events[BATCH_SIZE] = {0};

        for (unsigned index = 0; index < BATCH_SIZE; ++index)
        {
            hr = ID3D11Device_CreateQuery(device, &timestamp_desc, &timestamps[index]);
            if (FAILED(hr))
                return fail(device, "CreateQuery(timestamp)", hr);
            hr = ID3D11Device_CreateQuery(device, &event_desc, &events[index]);
            if (FAILED(hr))
                return fail(device, "CreateQuery(event)", hr);

            ID3D11DeviceContext_End(context, (ID3D11Asynchronous *)timestamps[index]);
            ID3D11DeviceContext_End(context, (ID3D11Asynchronous *)events[index]);
        }
        ID3D11DeviceContext_Flush(context);

        for (unsigned index = 0; index < BATCH_SIZE; ++index)
        {
            BOOL event_ready = FALSE;
            ULONGLONG deadline = GetTickCount64() + 15000;
            do
            {
                hr = ID3D11DeviceContext_GetData(
                    context, (ID3D11Asynchronous *)events[index],
                    &event_ready, sizeof(event_ready), 0);
                if (FAILED(hr))
                    return fail(device, "GetData(event)", hr);
                if (hr == S_OK && event_ready)
                    break;
                Sleep(0);
            } while (GetTickCount64() < deadline);

            if (hr != S_OK || !event_ready)
                return fail(device, "event completion timeout", hr);

            UINT64 timestamp = 0;
            hr = ID3D11DeviceContext_GetData(
                context, (ID3D11Asynchronous *)timestamps[index],
                &timestamp, sizeof(timestamp), D3D11_ASYNC_GETDATA_DONOTFLUSH);
            if (hr != S_OK)
            {
                fprintf(stderr,
                        "FAIL: event completed before prior timestamp round=%u index=%u hr=%08lx\n",
                        round, index, (unsigned long)hr);
                return fail(device, "incoherent event completion", hr);
            }
            ++completed;
        }

        for (unsigned index = 0; index < BATCH_SIZE; ++index)
        {
            ID3D11Query_Release(events[index]);
            ID3D11Query_Release(timestamps[index]);
        }
    }

    printf("PASS: %u event completions included every prior timestamp; removed_reason=%08lx\n",
           completed, (unsigned long)ID3D11Device_GetDeviceRemovedReason(device));
    ID3D11DeviceContext_Release(context);
    ID3D11Device_Release(device);
    return 0;
}
