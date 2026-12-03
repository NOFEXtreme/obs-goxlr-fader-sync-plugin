using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;
using FaderSync.GoXLR;
using GoXLRUtilityClient;
using ObsInterop;

namespace FaderSync.OBS;

internal static unsafe partial class GoXlrChannelSyncFilter
{
    // The video thread restores each device control once per connection.
    private static readonly ConditionalWeakTable<Utility,
        Dictionary<(string Serial, string Channel, bool? SubmixB), (int? A, int? B)>> RestoredControls = new();

    private sealed record Edit(Task<bool> Completion, int? Level, float ObsVolume, bool ObsMuted);

    private enum SyncPhase { Initial, Active, Restoring }

    private sealed class FilterContext(obs_source* source, FilterSettings settings)
    {
        private readonly object _parentLock = new();
        private obs_weak_source* _parent;
        private int _parentRevision;
        private FilterSettings _settings = settings;
        // The video thread owns the last inputs and any edit it submitted.
        private Utility? _lastUtility;
        private JsonObject? _lastStatus;
        private FilterSettings? _lastSettings;
        private ChannelState _channel;
        private SyncPhase _phase;
        private Edit? _edit;
        private float _volume;
        private int? _knownLevel;
        private string? _knownFullMute;
        private int _lastParentRevision;
        private bool _hasChannel, _volumeMasked;

        public bool ReportedUpdateError;

        public FilterSettings Settings
        {
            get => Volatile.Read(ref _settings);
            set => Volatile.Write(ref _settings, value);
        }

        public void Sync()
        {
            // Read completion first. A successful command has already published its change.
            var editCompleted = _edit?.Completion.IsCompletedSuccessfully == true;
            var utility = UtilitySingleton.Connection;
            var status = utility?.Status;
            if (status is null) utility = null;
            var current = Settings;
            var connectionChanged = !ReferenceEquals(_lastUtility, utility);
            var settingsChanged = !ReferenceEquals(_lastSettings, current);
            var statusChanged = !ReferenceEquals(_lastStatus, status);
            var previous = _channel;
            var hadChannel = _hasChannel;
            if (statusChanged || connectionChanged || settingsChanged)
            {
                if (settingsChanged && _lastSettings is { } old && !current.SameChannel(old))
                    ResetSync();
                if (connectionChanged)
                {
                    if (_phase == SyncPhase.Active) _phase = SyncPhase.Restoring;
                    _edit = null;
                }

                var refreshProperties = statusChanged &&
                    PropertiesChanged(GetMixers(_lastStatus), GetMixers(status), current);
                _hasChannel = TryGetChannelState(status, current, out var updated);
                if (_hasChannel)
                {
                    _channel = updated;
                    if (settingsChanged || !hadChannel || !updated.SameVolume(previous, current))
                        _volume = updated.SilencesObs(current)
                            ? 0
                            : ChannelVolume.ToObsVolume(updated.Level, current.OffsetMultiplier);
                }

                _lastUtility = utility;
                _lastStatus = status;
                _lastSettings = current;
                if (refreshProperties) Obs.obs_source_update_properties(source);
            }

            if ((!_hasChannel && _phase != SyncPhase.Restoring) || Obs.obs_source_enabled(source) == 0)
            {
                ResetSync();
                return;
            }

            var parent = GetParent(out var revision);
            if (parent is null)
            {
                ResetSync();
                return;
            }

            try
            {
                if (revision != _lastParentRevision) ResetSync();
                _lastParentRevision = revision;
                if (!_hasChannel || utility is null || status is null)
                {
                    // A change away from a forced zero makes later OBS values user-controlled again.
                    if (_volumeMasked && Obs.obs_source_get_volume(parent) != 0) _volumeMasked = false;
                    if (_knownFullMute is not null && !current.MuteViaVolume && Obs.obs_source_muted(parent) == 0)
                        _knownFullMute = null;
                    return;
                }

                var state = _channel;
                if (!state.SameMix(previous) || (!connectionChanged && hadChannel && state.Profile != previous.Profile))
                    ResetSync();
                if (!float.IsFinite(_volume))
                {
                    ResetSync();
                    return;
                }

                var obsVolume = Obs.obs_source_get_volume(parent);
                var obsMuted = !current.MuteViaVolume && Obs.obs_source_muted(parent) != 0;
                if (_phase == SyncPhase.Restoring)
                {
                    if (obsVolume != 0) _volumeMasked = false;
                    if (!current.MuteViaVolume && !obsMuted) _knownFullMute = null;
                    if (RestoreControls(utility, status, current, state, obsVolume, obsMuted, editCompleted))
                        return;
                }

                var reset = _phase != SyncPhase.Active || settingsChanged;
                if (reset) _edit = null;
                _phase = SyncPhase.Active;
                SyncControls(parent, utility, status, current, state, previous, obsVolume, obsMuted, reset, editCompleted);
            }
            finally
            {
                Obs.obs_source_release(parent);
            }
        }

        private void ResetSync()
        {
            _phase = SyncPhase.Initial;
            _volumeMasked = false;
            _edit = null;
            _knownLevel = null;
            _knownFullMute = null;
        }

        private bool RestoreControls(Utility utility, JsonObject status, FilterSettings settings, ChannelState state,
            float obsVolume, bool obsMuted, bool editCompleted)
        {
            if (utility.CommandPending || (_edit is not null && !editCompleted))
                return true;

            // A new OBS edit after an acknowledged command is ordinary live control.
            var confirmed = _edit?.Completion.Result == true ? _edit : null;
            // Remember a confirmed level before an All mute can hide it.
            if (confirmed?.Level == state.Level && !state.LevelHidden)
                _knownLevel = state.Level;
            var newerMute = !settings.MuteViaVolume && confirmed is not null && obsMuted != confirmed.ObsMuted &&
                (confirmed.Level.HasValue || state.Muted == confirmed.ObsMuted);
            var newerVolume = state.Device == "Full" && confirmed is not null && obsVolume != confirmed.ObsVolume &&
                (confirmed.Level is null || state.Level == confirmed.Level);
            var restored = RestoredControls.GetOrCreateValue(utility);
            var muteKey = (settings.DeviceSerial, settings.ChannelName, (bool?)null);
            var muteClaimed = restored.TryGetValue(muteKey, out var beforeMute);
            if (state.LevelHidden && (state.SubmixB ? beforeMute.B : beforeMute.A) is { } visibleLevel)
                _knownLevel = visibleLevel;

            string? requestedMute = obsMuted ? "MutedToX" : "Unmuted";
            if (settings.MuteViaVolume)
            {
                // Leave a full mute already in place available for a Sync filter to clear.
                requestedMute = state.MutesAll ? null : _knownFullMute;
                if (requestedMute == "MutedToX" && state.MuteType != "All") requestedMute = "MutedToAll";
            }
            else if (obsMuted && _knownFullMute == "MutedToAll")
            {
                requestedMute = "MutedToAll";
            }

            var restoreMute = requestedMute is not null &&
                (state.CanSetMute || (requestedMute == "MutedToAll" && state.HasMuteControl)) &&
                (newerMute || !muteClaimed);
            var unmuteFirst = restoreMute && requestedMute == "Unmuted" && state.RestoresLevelOnUnmute;
            var volumeKey = (settings.DeviceSerial, settings.ChannelName, (bool?)(state.SubmixB && state.IndependentSubmix));
            int? requestedLevel = null;

            // Clear an existing All mute before changing its stored level. For a new All mute, set the level first.
            if (!unmuteFirst && state.CanSetControls && !state.RestoresLevelOnUnmute &&
                (newerVolume || !restored.ContainsKey(volumeKey)))
            {
                if (_volumeMasked && obsVolume == 0) requestedLevel = _knownLevel;
                else if (CanConvertVolume(obsVolume, settings))
                    requestedLevel = ChannelVolume.ToGoXlrLevel(obsVolume, settings.OffsetMultiplier, state.Level);
                if (requestedLevel == state.Level)
                {
                    _knownLevel = state.Level;
                    restored.TryAdd(volumeKey, default);
                    requestedLevel = null;
                }
            }

            if (requestedLevel is null)
            {
                if (!restoreMute) return false;
                if (requestedMute == "MutedToAll" ? state.LongMute : (requestedMute != "Unmuted") == state.Muted)
                {
                    restored.TryAdd(muteKey, default);
                    return false;
                }
            }

            var hidesMain = requestedLevel is null &&
                (requestedMute == "MutedToAll" || (requestedMute == "MutedToX" && state.MuteType == "All")) &&
                state.Device == "Full" && !state.LockFaders && !state.MutesAll;
            var levelsBeforeMute = hidesMain ? ReadLevels(status, settings) : default;
            // Independent B can restore its own level now, but All would hide a pending A level.
            if (hidesMain && state.SubmixB && state.IndependentSubmix && levelsBeforeMute.A.HasValue &&
                MainRestorePending())
                return true;

            if (SubmitEdit(utility, status, settings, state, obsVolume, obsMuted, requestedLevel, requestedMute)
                is { } command)
            {
                _edit = command;
                // Other filters on this channel can miss the visible levels before the All patch.
                if (hidesMain)
                    restored[muteKey] = levelsBeforeMute;
                else
                    restored.TryAdd(requestedLevel.HasValue ? volumeKey : muteKey, default);
            }
            return true;
        }

        private struct MainRestoreQuery
        {
            public void* Requester;
            public bool Pending;
        }

        private bool MainRestorePending()
        {
            var query = new MainRestoreQuery { Requester = Obs.obs_obj_get_data(source) };
            Obs.obs_enum_all_sources(&CheckMainRestore, &query);
            return query.Pending;
        }

        [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
        private static byte CheckMainRestore(void* data, obs_source* source)
        {
            if (Obs.obs_source_get_type(source) != obs_source_type.OBS_SOURCE_TYPE_FILTER ||
                Obs.obs_source_enabled(source) == 0 || Obs.obs_source_removed(source) != 0 ||
                !FilterId.SequenceEqual(MemoryMarshal.CreateReadOnlySpanFromNullTerminated(
                    (byte*)Obs.obs_source_get_id(source))))
                return 1;

            var query = (MainRestoreQuery*)data;
            var context = Obs.obs_obj_get_data(source);
            if (context is null || context == query->Requester ||
                !GetContext(context).WillRestoreMainFor(GetContext(query->Requester)))
                return 1;

            query->Pending = true;
            return 0;
        }

        private bool WillRestoreMainFor(FilterContext requester)
        {
            if (_phase == SyncPhase.Initial ||
                (_phase == SyncPhase.Active && ReferenceEquals(_lastUtility, requester._lastUtility)))
                return false;

            var current = Settings;
            var target = requester._lastSettings!;
            if (current.SubmixB || current.DeviceSerial != target.DeviceSerial || current.ChannelName != target.ChannelName ||
                _lastSettings?.SameChannel(current) != true || _channel.Device != requester._channel.Device)
                return false;

            lock (_parentLock)
                return _parent is not null && _parentRevision == _lastParentRevision;
        }

        private static bool CanConvertVolume(float obsVolume, FilterSettings settings) =>
            float.IsFinite(obsVolume) && settings.OffsetMultiplier is > 0 and <= float.MaxValue;

        private void SyncControls(obs_source* parent, Utility utility, JsonObject status, FilterSettings settings,
            ChannelState state, ChannelState before, float obsVolume, bool obsMuted, bool reset, bool editCompleted)
        {
            var levelHidden = state.LevelHidden;
            _volumeMasked = levelHidden || state.SilencesObs(settings);
            if (!levelHidden) _knownLevel = state.Level;
            _knownFullMute = state.MutesAll ? state.MuteState : null;
            var volumeChanged = obsVolume != _volume;
            var muteChanged = !settings.MuteViaVolume && obsMuted != state.Muted;
            if (!volumeChanged && !muteChanged && _edit is null) return;

            var pullVolume = reset || !state.SameVolume(before, settings);
            var pullMute = reset || !state.SameMute(before);
            if (_edit is { } edit)
            {
                // A matching echo leaves any newer OBS edit in place. A different device change wins.
                if (edit.Level is { } level && (pullVolume || editCompleted))
                {
                    pullVolume = obsVolume == edit.ObsVolume ||
                        (pullVolume && (state.Level != level ||
                         state.HoldsVolume(settings) != before.HoldsVolume(settings) ||
                         (editCompleted && !edit.Completion.Result)));
                    _edit = null;
                }
                else if (edit.Level is null && (pullMute || editCompleted))
                {
                    pullMute = obsMuted == edit.ObsMuted ||
                        (pullMute && (state.Muted != edit.ObsMuted || state.Fader != before.Fader ||
                         state.MuteType != before.MuteType || (editCompleted && !edit.Completion.Result)));
                    _edit = null;
                }
            }

            var sendingMute = muteChanged && !pullMute && state.CanSetMute;
            if (sendingMute)
            {
                muteChanged = false;
                if (_edit is null && !utility.CommandPending)
                    _edit = SubmitEdit(utility, status, settings, state, obsVolume, obsMuted);
            }

            if (volumeChanged && !pullVolume && state.Device == "Full" && !state.HoldsVolume(settings) &&
                CanConvertVolume(obsVolume, settings))
            {
                if (sendingMute || _edit is not null || utility.CommandPending)
                {
                    volumeChanged = false;
                }
                else
                {
                    var level = ChannelVolume.ToGoXlrLevel(obsVolume, settings.OffsetMultiplier, state.Level);
                    if (level != state.Level)
                    {
                        volumeChanged = false;
                        _edit = SubmitEdit(utility, status, settings, state, obsVolume, obsMuted, level);
                    }
                }
            }

            if (muteChanged && state.Muted) Obs.obs_source_set_muted(parent, 1);
            if (volumeChanged) Obs.obs_source_set_volume(parent, _volume);
            if (muteChanged && !state.Muted) Obs.obs_source_set_muted(parent, 0);

            if (settings.VerboseLogging && (volumeChanged || muteChanged))
                Log.Info($"Synchronized '{settings.ChannelName}' (target gain: {_volume}, GoXLR muted: {state.Muted})");
        }

        private static Edit? SubmitEdit(Utility utility, JsonObject status, FilterSettings settings,
            ChannelState state, float obsVolume, bool obsMuted, int? level = null, string? requestedMute = null)
        {
            var name = level.HasValue
                ? (state.SubmixB ? "SetSubMixVolume" : "SetVolume")
                : "SetFaderMuteState";
            var target = level.HasValue ? settings.ChannelName : state.Fader!;
            var value = level is { } position ? JsonValue.Create(position)! :
                JsonValue.Create(requestedMute ?? (obsMuted ? "MutedToX" : "Unmuted"))!;
            var command = utility.TrySendCommand(status, settings.DeviceSerial, name, target, value,
                next => !TryGetChannelState(next, settings, out var updated) || !state.SameMix(updated) ||
                        state.Profile != updated.Profile ||
                        (level.HasValue ? !state.SameVolume(updated, settings) : !state.SameMute(updated)));
            if (command is null) return null;

            if (settings.VerboseLogging)
                Log.Info($"Requested GoXLR {name} for '{settings.ChannelName}': {value}");
            return new Edit(command, level, obsVolume, obsMuted);
        }

        public void SetParent(obs_source* parent)
        {
            lock (_parentLock)
            {
                var previous = _parent;
                _parent = parent is null ? null : Obs.obs_source_get_weak_source(parent);
                _parentRevision++;
                if (previous is not null) Obs.obs_weak_source_release(previous);
            }
        }

        private obs_source* GetParent(out int revision)
        {
            lock (_parentLock)
            {
                revision = _parentRevision;
                return _parent is null ? null : Obs.obs_weak_source_get_source(_parent);
            }
        }
    }
}
