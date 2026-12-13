defmodule Beampop.Application do
  @moduledoc false

  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    preferred = Beampop.preferred_port()

    port =
      case Beampop.find_available_port(preferred) do
        {:ok, selected} ->
          if selected != preferred do
            Logger.warning(
              "Port #{preferred} is already in use; falling back to port #{selected}"
            )
          end

          selected

        {:error, _} ->
          preferred
      end

    Application.put_env(:beampop, :active_port, port)
    ip = Beampop.IpResolver.lan_ip()

    children = [
      Beampop.ParentWatchdog,
      Beampop.RoomServer,
      {Bandit, plug: Beampop.Router, ip: {0, 0, 0, 0}, port: port}
    ]

    opts = [strategy: :one_for_one, name: Beampop.Supervisor]

    case Supervisor.start_link(children, opts) do
      {:ok, pid} ->
        Logger.info(
          "BeamPop server started on http://#{ip}:#{port} (listening on 0.0.0.0:#{port})"
        )

        {:ok, pid}

      error ->
        error
    end
  end
end
