defmodule Beampop.ParentWatchdog do
  @moduledoc """
  Monitors the host desktop process (`BEAMPOP_PARENT_PID`) when launched by Tauri.
  If the parent process disappears unexpectedly (e.g. force-quit or crash),
  cleanly shuts down the BEAM VM so no orphan background server remains.
  """

  use GenServer
  require Logger

  @check_interval_ms 2_000

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  @impl true
  def init(_) do
    case parse_parent_pid(System.get_env("BEAMPOP_PARENT_PID")) do
      {:ok, pid} ->
        schedule_check()
        {:ok, %{parent_pid: pid}}

      :none ->
        {:ok, %{parent_pid: nil}}
    end
  end

  @impl true
  def handle_info(:check_parent, %{parent_pid: nil} = state) do
    {:noreply, state}
  end

  @impl true
  def handle_info(:check_parent, %{parent_pid: parent_pid} = state) do
    if parent_alive?(parent_pid) do
      schedule_check()
      {:noreply, state}
    else
      Logger.info("Parent process #{parent_pid} exited; shutting down BeamPop server cleanly")
      System.stop(0)
      {:noreply, %{state | parent_pid: nil}}
    end
  end

  defp schedule_check do
    Process.send_after(self(), :check_parent, @check_interval_ms)
  end

  defp parse_parent_pid(nil), do: :none

  defp parse_parent_pid(str) do
    case Integer.parse(String.trim(str)) do
      {pid, ""} when pid > 1 -> {:ok, pid}
      _ -> :none
    end
  end

  defp parent_alive?(pid) do
    case :os.type() do
      {:unix, _} ->
        case System.cmd("kill", ["-0", Integer.to_string(pid)], stderr_to_stdout: true) do
          {_, 0} -> true
          _ -> false
        end

      {:win32, _} ->
        case System.cmd("tasklist", ["/FI", "PID eq #{pid}", "/NH"], stderr_to_stdout: true) do
          {out, 0} -> String.contains?(out, Integer.to_string(pid))
          _ -> true
        end
    end
  rescue
    _ -> true
  end
end
