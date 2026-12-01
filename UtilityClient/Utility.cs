using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using GoXLRUtilityClient.Native;
using Json.Patch;

namespace GoXLRUtilityClient;

public class Utility(Action<string>? warn = null) : WebsocketClient
{
    private const ulong StatusRequestId = 1;
    private static readonly TimeSpan ConnectionTimeout = TimeSpan.FromSeconds(5);
    private readonly object _commands = new();
    private JsonObject? _status;
    private CancellationTokenSource? _receiving;
    private ulong _requestId = StatusRequestId;
    private PendingCommand? _pending;
    private Task<bool>? _commandTask;
    private bool _commandTimedOut;

    public JsonObject? Status => Volatile.Read(ref _status);
    public bool CommandPending => Volatile.Read(ref _pending) is not null;
    public bool CommandTimedOut => Volatile.Read(ref _commandTimedOut);

    public async Task ConnectAsync(CancellationToken cancellationToken = default)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(ConnectionTimeout);

        var pipeName = OperatingSystem.IsWindows() ? "@goxlr.socket" : "/tmp/goxlr.socket";
        string response;
        using (var socketClient = new SocketClient(pipeName))
        {
            await socketClient.ConnectAsync(timeout.Token).ConfigureAwait(false);
            await socketClient.SendMessageAsync("\"GetStatus\"", timeout.Token).ConfigureAwait(false);
            response = await socketClient.ReadMessageAsync(timeout.Token).ConfigureAwait(false);
        }

        var httpSettings = JsonNode.Parse(response)?["Status"]?["config"]?["http_settings"];
        if (httpSettings?["enabled"]?.GetValue<bool>() == false)
            throw new InvalidDataException("Enable the HTTP server in GoXLR Utility to synchronize sources.");
        var host = httpSettings?["bind_address"]?.GetValue<string>();
        var port = httpSettings?["port"]?.GetValue<int>();
        if (string.IsNullOrEmpty(host) || port is not (> 0 and <= 65535))
            throw new InvalidDataException("GoXLR Utility did not report a valid websocket address.");

        var address = host switch { "0.0.0.0" => "127.0.0.1", "::" => "::1", _ => host };
        var uri = new UriBuilder("ws", address, port.Value, "/api/websocket").Uri;
        await GetStatusAsync(uri, timeout.Token).ConfigureAwait(false);
    }

    private async Task GetStatusAsync(Uri uri, CancellationToken cancellationToken)
    {
        await OpenAsync(uri, cancellationToken).ConfigureAwait(false);
        await SendMessageAsync($$"""{"id":{{StatusRequestId}},"data":"GetStatus"}""", cancellationToken).ConfigureAwait(false);

        while (await ReceiveMessageAsync(cancellationToken).ConfigureAwait(false) is { } message)
        {
            var data = ReadData(message, out var id);
            if (id != StatusRequestId) continue;

            if (data is not JsonObject response || response["Status"] is not JsonObject status ||
                status["mixers"] is not JsonObject)
                throw new InvalidDataException("GoXLR Utility returned an invalid status snapshot.");

            Volatile.Write(ref _status, status);
            return;
        }

        throw new EndOfStreamException("GoXLR Utility disconnected before sending its status.");
    }

    public async Task ReceiveUpdatesAsync(CancellationToken cancellationToken)
    {
        using var receiving = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        lock (_commands) _receiving = receiving;
        try
        {
            while (await ReceiveMessageAsync(receiving.Token).ConfigureAwait(false) is { } message)
            {
                var data = ReadData(message, out var id);
                if (data is JsonObject entry && entry.TryGetPropertyValue("Patch", out var changes))
                    ApplyPatch(changes);
                else
                    ReadCommandReply(id, data);
            }
        }
        finally
        {
            Task<bool>? command;
            lock (_commands)
            {
                Volatile.Write(ref _status, null);
                _receiving = null;
                command = _commandTask;
            }

            receiving.Cancel();
            if (command is not null) await command.ConfigureAwait(false);
        }
    }

    // At most one command is in flight on this connection. The caller retains any newer OBS edit.
    public Task<bool>? TrySendCommand(JsonObject snapshot, string serial, string name, string target,
        JsonValue value, Func<JsonObject, bool> changed)
    {
        lock (_commands)
        {
            if (_pending is not null || !ReferenceEquals(snapshot, Status) ||
                _receiving is not { IsCancellationRequested: false } receiving)
                return null;

            var command = new PendingCommand(++_requestId, changed);
            Volatile.Write(ref _pending, command);
            return _commandTask = Task.Run(() => SendCommandAsync(command, serial, name, target, value, receiving.Token));
        }
    }

    private async Task<bool> SendCommandAsync(PendingCommand command, string serial, string name, string target,
        JsonValue value, CancellationToken cancellationToken)
    {
        try
        {
            var message = new JsonObject
            {
                ["id"] = command.Id,
                ["data"] = new JsonObject
                {
                    ["Command"] = new JsonArray(serial, new JsonObject { [name] = new JsonArray(target, value) }),
                },
            }.ToJsonString();

            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeout.CancelAfter(ConnectionTimeout);
            lock (_commands)
            {
                if (_receiving is null || cancellationToken.IsCancellationRequested || command.ObservedChange)
                    return false;
            }

            await SendMessageAsync(message, timeout.Token).ConfigureAwait(false);
            var error = await command.Result.Task.WaitAsync(timeout.Token).ConfigureAwait(false);
            if (error is null) return true;
            warn?.Invoke($"GoXLR Utility rejected {name} for '{target}': {error}");
        }
        catch (Exception exception)
        {
            if (!cancellationToken.IsCancellationRequested)
            {
                var timedOut = exception is OperationCanceledException;
                var reason = timedOut
                    ? "Timed out waiting for the reply or state change"
                    : exception.Message;
                Volatile.Write(ref _commandTimedOut, timedOut);
                lock (_commands) _receiving = null;
                warn?.Invoke($"{reason} for {name} ('{target}'). Reconnecting to GoXLR Utility.");
                // The command may have taken effect. Start with a new snapshot instead of retrying it.
                Abort();
            }
        }
        finally
        {
            lock (_commands)
            {
                Volatile.Write(ref _pending, null);
                _commandTask = null;
            }
        }

        return false;
    }

    private void ApplyPatch(JsonNode? changes)
    {
        if (changes is not JsonArray) throw new JsonException("GoXLR Utility returned an invalid patch.");
        var patch = changes.Deserialize(UtilityJsonContext.Default.JsonPatch)!;
        var result = patch.Apply(Status);
        // Patch.Apply creates a copy, so readers can finish using the published snapshot.
        if (!result.IsSuccess || result.Result is not JsonObject status || status["mixers"] is not JsonObject)
            throw new InvalidDataException("GoXLR Utility patch could not be applied to the current status.");

        lock (_commands)
        {
            Volatile.Write(ref _status, status);
            if (_pending is not { ObservedChange: false } command || !command.Changed(status)) return;
            command.ObservedChange = true;
            if (command.Acknowledged) command.Result.TrySetResult(null);
        }
    }

    private void ReadCommandReply(ulong id, JsonNode data)
    {
        lock (_commands)
        {
            if (_pending is not { } command || id != command.Id) return;
            if (data is JsonValue success && success.TryGetValue<string>(out var response) && response == "Ok")
            {
                command.Acknowledged = true;
                if (command.ObservedChange) command.Result.TrySetResult(null);
            }
            else if (data is JsonObject failure && failure["Error"] is JsonValue error &&
                error.TryGetValue<string>(out var message))
            {
                command.Result.TrySetResult(message);
            }
            else
            {
                throw new JsonException("GoXLR Utility returned an invalid command reply.");
            }
        }
    }

    private static JsonNode ReadData(string message, out ulong id)
    {
        if (JsonNode.Parse(message) is not JsonObject root || root["id"] is not JsonValue idValue ||
            !idValue.TryGetValue(out id) || root["data"] is not { } data)
            throw new JsonException("GoXLR Utility returned an invalid websocket message.");

        return data;
    }

    private sealed class PendingCommand(ulong id, Func<JsonObject, bool> changed)
    {
        public readonly ulong Id = id;
        public readonly Func<JsonObject, bool> Changed = changed;
        public readonly TaskCompletionSource<string?> Result = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public bool Acknowledged, ObservedChange;
    }
}

[JsonSerializable(typeof(JsonPatch))]
internal partial class UtilityJsonContext : JsonSerializerContext;
