defmodule Beampop.RateLimiter do
  @moduledoc """
  Per-client token buckets for student input, keyed by remote IP.

  Limiting per IP (instead of per WebSocket connection) means opening extra
  tabs or connections does not multiply a student's budget. On a classroom LAN
  every phone has its own address, so one IP is one device.

  Buckets live in a public ETS table so socket processes check them without a
  GenServer round-trip. Concurrent connections from the same IP may race on a
  read-modify-write and slightly overshoot, which is acceptable for this
  purpose. The owning process periodically drops idle buckets.
  """

  use GenServer

  @table __MODULE__

  # Up to @capacity tokens, refilled at @refill_per_sec. The student UI already
  # throttles itself to ~5 reactions/sec, which fits comfortably.
  @capacity 10
  @refill_per_sec 5

  @sweep_interval_ms 60_000
  @idle_ms 60_000

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  @doc """
  Takes `cost` tokens from the bucket for `key` and returns `true`, or returns
  `false` (taking nothing) if the bucket does not hold enough tokens.
  """
  @spec allow?(term(), pos_integer()) :: boolean()
  def allow?(key, cost) when is_integer(cost) and cost > 0 do
    now = now_ms()

    tokens =
      case :ets.lookup(@table, key) do
        [{^key, tokens, last}] -> min(@capacity, tokens + (now - last) * @refill_per_sec / 1000)
        [] -> @capacity
      end

    if tokens >= cost do
      :ets.insert(@table, {key, tokens - cost, now})
      true
    else
      :ets.insert(@table, {key, tokens, now})
      false
    end
  end

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    schedule_sweep()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    cutoff = now_ms() - @idle_ms
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", cutoff}], [true]}])
    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, @sweep_interval_ms)

  defp now_ms, do: System.monotonic_time(:millisecond)
end
