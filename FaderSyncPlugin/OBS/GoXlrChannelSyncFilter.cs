using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using ObsInterop;

namespace FaderSync.OBS;

internal static unsafe partial class GoXlrChannelSyncFilter
{
    private static readonly Logger Log = new(nameof(GoXlrChannelSyncFilter));
    private static ReadOnlySpan<byte> FilterId => "FaderSyncPlugin/GoXlrChannelSyncFilter"u8;

    public static void Register()
    {
        fixed (byte* id = FilterId)
        {
            var info = new obs_source_info
            {
                id = (sbyte*)id,
                type = obs_source_type.OBS_SOURCE_TYPE_FILTER,
                output_flags = ObsSource.OBS_SOURCE_AUDIO,
                get_name = &GetName,
                create = &Create,
                destroy = &Destroy,
                video_tick = &Tick,
                filter_add = &FilterAdd,
                filter_remove = &FilterRemove,
                update = &Update,
                get_defaults = &GetDefaults,
                get_properties = &GetProperties,
            };
            // libobs retains the original ID as well as its own copy.
            ObsSource.obs_register_source_s(&info, (nuint)sizeof(obs_source_info));
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static sbyte* GetName(void* data)
    {
        fixed (byte* namePtr = "Sync volume with GoXLR Channel"u8)
        {
            return (sbyte*)namePtr;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void* Create(obs_data* settings, obs_source* source)
    {
        try
        {
            SelectDefaultDevice(settings);
            var context = new FilterContext(source, ReadSettings(settings));
            return (void*)GCHandle.ToIntPtr(GCHandle.Alloc(context));
        }
        catch (Exception exception)
        {
            Log.Error($"Could not create filter: {exception.Message}");
            return null;
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void Destroy(void* data)
    {
        if (data is null) return;
        var handle = GCHandle.FromIntPtr((IntPtr)data);
        try
        {
            ((FilterContext)handle.Target!).SetParent(null);
        }
        catch (Exception exception)
        {
            Log.Error($"Could not destroy filter: {exception.Message}");
        }
        finally
        {
            handle.Free();
        }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void FilterAdd(void* data, obs_source* parent) => SetParent(data, parent);

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void FilterRemove(void* data, obs_source* parent) => SetParent(data, null);

    private static void SetParent(void* data, obs_source* parent)
    {
        if (data is null) return;
        try
        {
            GetContext(data).SetParent(parent);
        }
        catch (Exception exception)
        {
            Log.Error($"Could not update filter parent: {exception.Message}");
        }
    }

    private static FilterContext GetContext(void* data) =>
        (FilterContext)GCHandle.FromIntPtr((IntPtr)data).Target!;

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void Tick(void* data, float seconds)
    {
        if (data is null) return;
        var context = GetContext(data);
        try
        {
            context.Sync();
            context.ReportedUpdateError = false;
        }
        catch (Exception exception)
        {
            if (!context.ReportedUpdateError) Log.Error($"Could not sync filter: {exception.Message}");
            context.ReportedUpdateError = true;
        }
    }
}
