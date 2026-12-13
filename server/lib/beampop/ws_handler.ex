defmodule Beampop.WsHandler do
  @moduledoc """
  WebSock handler for host overlay (/ws/host) and student controller (/ws/student).

  Students may only send reactions that exist in the current configuration
  (referenced by `id`) and free-text comments when enabled. Each student
  connection is rate limited with a small token bucket so a single client
  cannot flood the overlay.

  The host overlay only receives broadcasts; apart from `ping` it sends nothing.
  """

  @behaviour WebSock

  alias Beampop.RoomServer

  # Token bucket: up to @bucket_capacity tokens, refilled at @refill_per_sec.
  # A reaction costs 1 token, a text comment costs @text_cost tokens.
  # The student UI already throttles to ~5 reactions/sec, which fits comfortably.
  @bucket_capacity 10
  @refill_per_sec 5
  @text_cost 3

  @impl true
  def init(opts) do
    role = Keyword.fetch!(opts, :role)
    remote_ip = Keyword.get(opts, :remote_ip, "unknown")

    case role do
      :host ->
        %{student_count: count, config: config} = RoomServer.join_host(self())

        frames = [
          json_frame(%{type: "stats", student_count: count}),
          json_frame(%{type: "config", config: config})
        ]

        {:push, frames, %{role: :host, remote_ip: remote_ip}}

      :student ->
        %{config: config} = RoomServer.join_student(self())

        frames = [
          json_frame(%{type: "connected", role: "student"}),
          json_frame(%{type: "config", config: config})
        ]

        state = %{
          role: :student,
          remote_ip: remote_ip,
          config: config,
          tokens: @bucket_capacity,
          last_refill: now_ms()
        }

        {:push, frames, state}
    end
  end

  @impl true
  def handle_in({text, [opcode: :text]}, state) do
    case Jason.decode(text) do
      {:ok, %{"type" => "ping"}} ->
        {:push, json_frame(%{type: "pong"}), state}

      {:ok, msg} when is_map(msg) and state.role == :student ->
        {:ok, handle_student_message(msg, state)}

      _ ->
        {:ok, state}
    end
  end

  def handle_in(_frame, state) do
    {:ok, state}
  end

  @impl true
  def handle_info({:send_json, %{type: "config", config: config} = payload}, state) do
    {:push, json_frame(payload), Map.put(state, :config, config)}
  end

  def handle_info({:send_json, payload}, state) do
    {:push, json_frame(payload), state}
  end

  def handle_info(_msg, state) do
    {:ok, state}
  end

  defp handle_student_message(%{"type" => "reaction", "id" => id}, state) when is_binary(id) do
    case Enum.find(Map.get(state.config, "reactions", []), &(&1["id"] == id)) do
      nil ->
        state

      reaction ->
        with_tokens(state, 1, fn ->
          RoomServer.broadcast_reaction(reaction, state.remote_ip)
        end)
    end
  end

  defp handle_student_message(%{"type" => "text", "text" => text}, state)
       when is_binary(text) do
    if Map.get(state.config, "allow_text", true) do
      with_tokens(state, @text_cost, fn ->
        RoomServer.broadcast_text(text, state.remote_ip)
      end)
    else
      state
    end
  end

  defp handle_student_message(_msg, state), do: state

  defp with_tokens(state, cost, fun) do
    state = refill(state)

    if state.tokens >= cost do
      fun.()
      %{state | tokens: state.tokens - cost}
    else
      state
    end
  end

  defp refill(state) do
    now = now_ms()
    elapsed = max(now - state.last_refill, 0)
    tokens = min(@bucket_capacity, state.tokens + elapsed * @refill_per_sec / 1000)
    %{state | tokens: tokens, last_refill: now}
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  defp json_frame(payload), do: {:text, Jason.encode!(payload)}
end
