defmodule Beampop.WsHandler do
  @moduledoc """
  WebSock handler for host overlay (/ws/host) and student controller (/ws/student).
  """

  @behaviour WebSock
  require Logger

  alias Beampop.RoomServer

  @impl true
  def init(opts) do
    role = Keyword.fetch!(opts, :role)
    remote_ip = Keyword.get(opts, :remote_ip, "unknown")

    case role do
      :host ->
        %{student_count: count, config: config} = RoomServer.join_host(self())

        frames = [
          {:text, Jason.encode!(%{type: "stats", student_count: count})},
          {:text, Jason.encode!(%{type: "config", config: config})}
        ]

        {:push, frames, %{role: :host, remote_ip: remote_ip}}

      :student ->
        %{config: config} = RoomServer.join_student(self())

        frames = [
          {:text, Jason.encode!(%{type: "connected", role: "student"})},
          {:text, Jason.encode!(%{type: "config", config: config})}
        ]

        {:push, frames, %{role: :student, remote_ip: remote_ip}}
    end
  end

  @impl true
  def handle_in({text, [opcode: :text]}, %{role: :student} = state) do
    case Jason.decode(text) do
      {:ok, %{"type" => "reaction", "id" => id}} when is_binary(id) ->
        config = RoomServer.get_config()

        case Enum.find(Map.get(config, "reactions", []), &(&1["id"] == id)) do
          nil -> :ok
          reaction -> RoomServer.broadcast_reaction(reaction, state.remote_ip)
        end

        {:ok, state}

      {:ok, %{"type" => "reaction", "emoji" => emoji}} when is_binary(emoji) ->
        trimmed = String.trim(emoji)

        if byte_size(trimmed) > 0 and byte_size(trimmed) <= 32 do
          RoomServer.broadcast_reaction(%{"kind" => "emoji", "value" => trimmed}, state.remote_ip)
        end

        {:ok, state}

      {:ok, %{"type" => "text", "text" => msg_text}} when is_binary(msg_text) ->
        config = RoomServer.get_config()

        if Map.get(config, "allow_text", true) do
          RoomServer.broadcast_text(msg_text, state.remote_ip)
        end

        {:ok, state}

      {:ok, %{"type" => "ping"}} ->
        {:push, {:text, Jason.encode!(%{type: "pong"})}, state}

      _ ->
        {:ok, state}
    end
  end

  @impl true
  def handle_in({text, [opcode: :text]}, %{role: :host} = state) do
    case Jason.decode(text) do
      {:ok, %{"type" => "reaction"} = msg} ->
        kind = Map.get(msg, "kind", "emoji")
        value = Map.get(msg, "value") || Map.get(msg, "emoji")

        if is_binary(value) and value != "" do
          RoomServer.broadcast_reaction(
            %{
              "kind" => kind,
              "value" => value,
              "label" => Map.get(msg, "label", "")
            },
            state.remote_ip
          )
        end

        {:ok, state}

      {:ok, %{"type" => "text", "text" => msg_text}} when is_binary(msg_text) ->
        RoomServer.broadcast_text(msg_text, state.remote_ip)
        {:ok, state}

      {:ok, %{"type" => "ping"}} ->
        {:push, {:text, Jason.encode!(%{type: "pong"})}, state}

      _ ->
        {:ok, state}
    end
  end

  @impl true
  def handle_in(_frame, state) do
    {:ok, state}
  end

  @impl true
  def handle_info({:send_json, payload}, state) do
    {:push, {:text, Jason.encode!(payload)}, state}
  end

  @impl true
  def handle_info(_msg, state) do
    {:ok, state}
  end

  @impl true
  def terminate(_reason, _state) do
    :ok
  end
end
