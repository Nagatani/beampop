defmodule Beampop.RoomServer do
  @moduledoc """
  In-memory GenServer managing connected host overlays, student controllers,
  live reaction/text broadcasts, and runtime reaction configuration.
  """

  use GenServer
  require Logger

  @default_reactions [
    %{"id" => "clap", "label" => "拍手", "kind" => "emoji", "value" => "👏"},
    %{"id" => "idea", "label" => "なるほど", "kind" => "emoji", "value" => "💡"},
    %{"id" => "question", "label" => "質問・むずかしい", "kind" => "emoji", "value" => "❓"},
    %{"id" => "fire", "label" => "熱い", "kind" => "emoji", "value" => "🔥"},
    %{"id" => "good", "label" => "いいね", "kind" => "emoji", "value" => "👍"}
  ]

  @default_config %{
    "reactions" => @default_reactions,
    "allow_text" => true,
    "max_text_length" => 40
  }

  # --- Client API ---

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  def default_config, do: @default_config

  @spec join_host(pid()) :: %{student_count: non_neg_integer(), config: map()}
  def join_host(pid \\ self()) do
    GenServer.call(__MODULE__, {:join_host, pid})
  end

  @spec join_student(pid()) :: %{config: map()}
  def join_student(pid \\ self()) do
    GenServer.call(__MODULE__, {:join_student, pid})
  end

  @spec get_config() :: map()
  def get_config do
    GenServer.call(__MODULE__, :get_config)
  end

  @spec update_config(map()) :: {:ok, map()} | {:error, String.t()}
  def update_config(new_config) when is_map(new_config) do
    GenServer.call(__MODULE__, {:update_config, new_config})
  end

  @spec broadcast_reaction(map() | String.t()) :: :ok
  def broadcast_reaction(emoji) when is_binary(emoji) do
    broadcast_reaction(%{"kind" => "emoji", "value" => emoji})
  end

  def broadcast_reaction(reaction) when is_map(reaction) do
    GenServer.cast(__MODULE__, {:broadcast_reaction, reaction})
  end

  @spec broadcast_text(String.t()) :: :ok
  def broadcast_text(text) when is_binary(text) do
    GenServer.cast(__MODULE__, {:broadcast_text, text})
  end

  @spec get_stats() :: %{student_count: non_neg_integer(), host_count: non_neg_integer()}
  def get_stats do
    GenServer.call(__MODULE__, :get_stats)
  end

  # --- Server Callbacks ---

  @impl true
  def init(_) do
    {:ok, %{hosts: %{}, students: %{}, config: @default_config}}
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

    {:reply, %{student_count: map_size(new_state.students), config: new_state.config}, new_state}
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
    {:reply, %{config: new_state.config}, new_state}
  end

  @impl true
  def handle_call(:get_config, _from, state) do
    {:reply, state.config, state}
  end

  @impl true
  def handle_call({:update_config, raw_config}, _from, state) do
    case sanitize_config(raw_config) do
      {:ok, clean_config} ->
        new_state = %{state | config: clean_config}
        broadcast_config(new_state)
        {:reply, {:ok, clean_config}, new_state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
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
  def handle_cast({:broadcast_reaction, reaction}, state) do
    kind = Map.get(reaction, "kind", "emoji")
    value = Map.get(reaction, "value") || Map.get(reaction, "emoji") || ""
    label = Map.get(reaction, "label", "")

    if is_binary(value) and value != "" do
      payload = %{
        type: "reaction",
        kind: kind,
        value: value,
        emoji: if(kind == "emoji", do: value, else: nil),
        label: label,
        id: System.unique_integer([:positive]),
        timestamp: System.system_time(:millisecond)
      }

      Enum.each(Map.keys(state.hosts), fn host_pid ->
        send(host_pid, {:send_json, payload})
      end)
    end

    {:noreply, state}
  end

  @impl true
  def handle_cast({:broadcast_text, raw_text}, state) do
    max_len = Map.get(state.config, "max_text_length", 40)

    clean_text =
      raw_text
      |> String.replace(~r/[\r\n\t]+/, " ")
      |> String.trim()
      |> String.slice(0, max_len)

    if clean_text != "" do
      payload = %{
        type: "text",
        text: clean_text,
        id: System.unique_integer([:positive]),
        timestamp: System.system_time(:millisecond)
      }

      Enum.each(Map.keys(state.hosts), fn host_pid ->
        send(host_pid, {:send_json, payload})
      end)
    end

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

  defp broadcast_config(state) do
    payload = %{
      type: "config",
      config: state.config
    }

    Enum.each(Map.keys(state.hosts), fn host_pid ->
      send(host_pid, {:send_json, payload})
    end)

    Enum.each(Map.keys(state.students), fn student_pid ->
      send(student_pid, {:send_json, payload})
    end)
  end

  defp sanitize_config(raw) when is_map(raw) do
    raw_reactions = Map.get(raw, "reactions", @default_reactions)

    if not is_list(raw_reactions) do
      {:error, "reactions must be a list"}
    else
      reactions =
        raw_reactions
        |> Enum.take(12)
        |> Enum.with_index(1)
        |> Enum.flat_map(fn {item, idx} -> sanitize_reaction_item(item, idx) end)

      if reactions == [] do
        {:error, "at least one valid reaction is required"}
      else
        allow_text = Map.get(raw, "allow_text", true) == true

        max_text_length =
          case Map.get(raw, "max_text_length", 40) do
            n when is_integer(n) and n >= 5 and n <= 100 -> n
            _ -> 40
          end

        {:ok,
         %{
           "reactions" => reactions,
           "allow_text" => allow_text,
           "max_text_length" => max_text_length
         }}
      end
    end
  end

  defp sanitize_reaction_item(item, idx) when is_map(item) do
    kind = Map.get(item, "kind", "emoji")
    value = item |> Map.get("value", "") |> to_string() |> String.trim()
    label = item |> Map.get("label", "") |> to_string() |> String.trim() |> String.slice(0, 24)
    id = item |> Map.get("id", "r_#{idx}") |> to_string() |> String.trim()
    id = if id == "", do: "r_#{idx}", else: String.slice(id, 0, 32)

    valid? =
      case kind do
        "emoji" -> byte_size(value) > 0 and byte_size(value) <= 32
        "text" -> String.length(value) > 0 and String.length(value) <= 20
        "image" -> String.starts_with?(value, "data:image/") and byte_size(value) <= 250_000
        _ -> false
      end

    if valid? do
      [
        %{
          "id" => id,
          "label" => if(label == "", do: fallback_label(kind, value), else: label),
          "kind" => kind,
          "value" => value
        }
      ]
    else
      []
    end
  end

  defp sanitize_reaction_item(_, _), do: []

  defp fallback_label("image", _value), do: "スタンプ"
  defp fallback_label(_kind, value), do: String.slice(value, 0, 12)
end
