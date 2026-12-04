defmodule Beampop.RoomServer do
  @moduledoc """
  In-memory GenServer managing connected host overlays and student controllers,
  broadcasting reactions and live connection counts.
  """

  use GenServer
  require Logger

  @type state :: %{
          hosts: %{pid() => reference()},
          students: %{pid() => reference()}
        }

  # --- Client API ---

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  @spec join_host(pid()) :: %{student_count: non_neg_integer()}
  def join_host(pid \\ self()) do
    GenServer.call(__MODULE__, {:join_host, pid})
  end

  @spec join_student(pid()) :: :ok
  def join_student(pid \\ self()) do
    GenServer.call(__MODULE__, {:join_student, pid})
  end

  @spec broadcast_reaction(String.t()) :: :ok
  def broadcast_reaction(emoji) when is_binary(emoji) do
    GenServer.cast(__MODULE__, {:broadcast_reaction, emoji})
  end

  @spec get_stats() :: %{student_count: non_neg_integer(), host_count: non_neg_integer()}
  def get_stats do
    GenServer.call(__MODULE__, :get_stats)
  end

  # --- Server Callbacks ---

  @impl true
  def init(_) do
    {:ok, %{hosts: %{}, students: %{}}}
  end

  @impl true
  def handle_call({:join_host, pid}, _from, state) do
    hosts =
      if Map.has_key?(state.hosts, pid) do
        state.hosts
      else
        ref = Process.monitor(pid)
        Map.put(state.hosts, pid, ref)
      end

    new_state = %{state | hosts: hosts}
    {:reply, %{student_count: map_size(new_state.students)}, new_state}
  end

  @impl true
  def handle_call({:join_student, pid}, _from, state) do
    students =
      if Map.has_key?(state.students, pid) do
        state.students
      else
        ref = Process.monitor(pid)
        Map.put(state.students, pid, ref)
      end

    new_state = %{state | students: students}
    broadcast_stats(new_state)
    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call(:get_stats, _from, state) do
    stats = %{
      student_count: map_size(state.students),
      host_count: map_size(state.hosts)
    }

    {:reply, stats, state}
  end

  @impl true
  def handle_cast({:broadcast_reaction, emoji}, state) do
    payload = %{
      type: "reaction",
      emoji: emoji,
      id: System.unique_integer([:positive]),
      timestamp: System.system_time(:millisecond)
    }

    Enum.each(Map.keys(state.hosts), fn host_pid ->
      send(host_pid, {:send_json, payload})
    end)

    {:noreply, state}
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, pid, _reason}, state) do
    cond do
      Map.has_key?(state.hosts, pid) ->
        {:noreply, %{state | hosts: Map.delete(state.hosts, pid)}}

      Map.has_key?(state.students, pid) ->
        new_state = %{state | students: Map.delete(state.students, pid)}
        broadcast_stats(new_state)
        {:noreply, new_state}

      true ->
        {:noreply, state}
    end
  end

  defp broadcast_stats(state) do
    payload = %{
      type: "stats",
      student_count: map_size(state.students)
    }

    Enum.each(Map.keys(state.hosts), fn host_pid ->
      send(host_pid, {:send_json, payload})
    end)
  end
end
