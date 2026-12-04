defmodule Beampop.WsHandler do
  @moduledoc """
  WebSock handler for host overlay (/ws/host) and student controller (/ws/student).
  """

  @behaviour WebSock
  require Logger

  alias Beampop.RoomServer

  @allowed_emojis MapSet.new(["👏", "💡", "❓", "🔥", "👍", "🎉", "😮", "❤️"])

  @impl true
  def init(opts) do
    role = Keyword.fetch!(opts, :role)

    case role do
      :host ->
        %{student_count: count} = RoomServer.join_host(self())
        init_msg = Jason.encode!(%{type: "stats", student_count: count})
        {:push, {:text, init_msg}, %{role: :host}}

      :student ->
        :ok = RoomServer.join_student(self())
        init_msg = Jason.encode!(%{type: "connected", role: "student"})
        {:push, {:text, init_msg}, %{role: :student}}
    end
  end

  @impl true
  def handle_in({text, [opcode: :text]}, %{role: :student} = state) do
    case Jason.decode(text) do
      {:ok, %{"type" => "reaction", "emoji" => emoji}} when is_binary(emoji) ->
        if valid_emoji?(emoji) do
          RoomServer.broadcast_reaction(emoji)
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

  defp valid_emoji?(emoji) do
    trimmed = String.trim(emoji)
    MapSet.member?(@allowed_emojis, trimmed) or (byte_size(trimmed) > 0 and byte_size(trimmed) <= 16)
  end
end
