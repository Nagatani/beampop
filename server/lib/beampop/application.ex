defmodule Beampop.Application do
  @moduledoc false

  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    port = select_port()
    Application.put_env(:beampop, :active_port, port)
    ip = Beampop.IpResolver.lan_ip()

    http_server =
      if Application.get_env(:beampop, :start_http_server, true) do
        [
          {
            Bandit,
            # Bound messages split across continuation frames too (default 8 MB);
            # per-frame limits are set per upgrade in Beampop.Router.
            plug: Beampop.Router,
            ip: {0, 0, 0, 0},
            port: port,
            websocket_options: [max_fragmented_message_size: 65_536]
          }
        ]
      else
        []
      end

    children = [Beampop.ParentWatchdog, Beampop.RateLimiter, Beampop.RoomServer | http_server]

    opts = [strategy: :one_for_one, name: Beampop.Supervisor]

    case Supervisor.start_link(children, opts) do
      {:ok, pid} when http_server != [] ->
        Logger.info(
          "BeamPop server started on http://#{ip}:#{port} (listening on 0.0.0.0:#{port})"
        )

        {:ok, pid}

      other ->
        other
    end
  end

  # When launched by the desktop app, Tauri has already probed for a free port and
  # tells the overlay which one to use, so the server must bind exactly that port:
  # silently falling back here would leave the overlay talking to the wrong port.
  # Standalone runs (`mix run`) keep the automatic fallback.
  defp select_port do
    preferred = Beampop.preferred_port()

    if launched_by_desktop?() do
      preferred
    else
      case Beampop.find_available_port(preferred) do
        {:ok, ^preferred} ->
          preferred

        {:ok, selected} ->
          Logger.warning("Port #{preferred} is already in use; falling back to port #{selected}")
          selected

        {:error, _} ->
          preferred
      end
    end
  end

  defp launched_by_desktop? do
    System.get_env("BEAMPOP_PARENT_PID") not in [nil, ""]
  end
end
