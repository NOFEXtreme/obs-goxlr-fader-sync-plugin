using System.Text.Json.Nodes;

namespace FaderSync.OBS;

internal static unsafe partial class GoXlrChannelSyncFilter
{
    private static JsonObject? GetMixers(JsonObject? status) => status?["mixers"] as JsonObject;

    private static string? DeviceType(JsonNode? mixer) =>
        ReadString(((mixer as JsonObject)?["hardware"] as JsonObject)?["device_type"]);

    private static bool SubmixAvailable(JsonObject? mixers, string serial, string channel)
    {
        var levels = (mixers?[serial] as JsonObject)?["levels"] as JsonObject;
        return !HasSharedVolume(channel) && TryReadLevel(GetSubmixInput(levels?["submix"], channel)?["volume"], out _);
    }

    private static bool HasSharedVolume(string channel) => channel is "Headphones" or "MicMonitor" or "LineOut";

    private static bool TryGetChannelState(JsonObject? status, FilterSettings settings, out ChannelState state)
    {
        state = default;
        if (GetMixers(status) is not { } mixers ||
            mixers[settings.DeviceSerial] is not JsonObject mixer ||
            mixer["levels"] is not JsonObject levels ||
            mixer["fader_status"] is not JsonObject { Count: > 0 } faders)
            return false;

        var submix = HasSharedVolume(settings.ChannelName) ? null : levels["submix"];
        // Utility provides B for inputs only. A missing or disabled Submix uses the common level.
        var submixB = settings.SubmixB && submix is not null;
        var input = GetSubmixInput(submix, settings.ChannelName);
        var volume = submixB
            ? input?["volume"]
            : (levels["volumes"] as JsonObject)?[settings.ChannelName];

        if (!TryReadLevel(volume, out var level))
            return false;

        var independentSubmix = ReadBool(input?["linked"]) == false;
        var lockFaders = ReadBool((mixer["settings"] as JsonObject)?["lock_faders"]) == true;
        state = new ChannelState(level, submixB, independentSubmix, lockFaders, DeviceType(mixer),
            ReadString(mixer["profile_name"]), null, null, null);
        for (var index = 0; index < faders.Count; index++)
        {
            var (key, entry) = faders.GetAt(index);
            if (entry is not JsonObject fader || fader["channel"] is not JsonValue channel ||
                !channel.TryGetValue<string>(out var channelName))
                return false;
            if (channelName != settings.ChannelName) continue;

            var muteState = ReadString(fader["mute_state"]);
            var muteType = ReadString(fader["mute_type"]);
            state = state with
            {
                Fader = key is "A" or "B" or "C" or "D" ? key : null,
                MuteState = muteState,
                MuteType = muteType,
            };
            return (muteState is "Unmuted" or "MutedToAll") ||
                (muteState == "MutedToX" &&
                 (state.SyncsMute || muteType is "ToVoiceChat" or "ToPhones" or "ToLineOut" or "ToStream2"));
        }

        // An incomplete list cannot tell us whether this channel is unassigned.
        return faders.ContainsKey("A") && faders.ContainsKey("B") && faders.ContainsKey("C") && faders.ContainsKey("D");
    }

    private static JsonObject? GetSubmixInput(JsonNode? submix, string channel)
    {
        var inputs = (submix as JsonObject)?["inputs"] as JsonObject;
        return inputs?[channel] as JsonObject;
    }

    private static bool TryReadLevel(JsonNode? node, out int level)
    {
        level = 0;
        return node is JsonValue value && value.TryGetValue(out level) && level is >= 0 and <= 255;
    }

    private static (int? A, int? B) ReadLevels(JsonObject status, FilterSettings settings)
    {
        var levels = (GetMixers(status)?[settings.DeviceSerial] as JsonObject)?["levels"] as JsonObject;
        var main = (levels?["volumes"] as JsonObject)?[settings.ChannelName];
        var submix = GetSubmixInput(levels?["submix"], settings.ChannelName)?["volume"];
        return (TryReadLevel(main, out var a) ? a : null, TryReadLevel(submix, out var b) ? b : null);
    }

    private static string? ReadString(JsonNode? node) =>
        node is JsonValue value && value.TryGetValue<string>(out var text) ? text : null;

    private static bool? ReadBool(JsonNode? node) =>
        node is JsonValue value && value.TryGetValue<bool>(out var flag) ? flag : null;

    private readonly record struct ChannelState(int Level, bool SubmixB, bool IndependentSubmix, bool LockFaders,
        string? Device, string? Profile, string? Fader, string? MuteState, string? MuteType)
    {
        public bool SyncsMute => MuteType is "All" or "ToStream" or "ToStreams";
        public bool LongMute => MuteState == "MutedToAll";
        public bool MutesAll => LongMute || (MuteState == "MutedToX" && MuteType == "All");
        public bool Muted => LongMute || (MuteState == "MutedToX" && SyncsMute);
        public bool CanSetControls => Device is "Full" or "Mini";
        public bool HasMuteControl => Fader is not null && CanSetControls;
        public bool CanSetMute => HasMuteControl && (Muted || SyncsMute);
        private bool MuteAffectsLevel => MutesAll && !(SubmixB && IndependentSubmix);
        // Utility keeps its own previous volume while the unlocked Full is fully muted.
        public bool RestoresLevelOnUnmute => MuteAffectsLevel && Device == "Full" && !LockFaders;
        public bool LevelHidden => RestoresLevelOnUnmute && Level == 0;
        public bool SilencesObs(FilterSettings settings) => settings.MuteViaVolume && Muted;
        public bool HoldsVolume(FilterSettings settings) => MuteAffectsLevel || SilencesObs(settings);

        public bool SameVolume(ChannelState other, FilterSettings settings) =>
            Level == other.Level && HoldsVolume(settings) == other.HoldsVolume(settings);

        public bool SameMute(ChannelState other) =>
            Fader == other.Fader && MuteState == other.MuteState && MuteType == other.MuteType;

        public bool SameMix(ChannelState other) => SubmixB == other.SubmixB && Device == other.Device;
    }
}
