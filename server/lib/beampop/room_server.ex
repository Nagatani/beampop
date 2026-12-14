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

  @max_logs 2000

  # Reaction config limits. The overlay downsizes stamp images to 128px PNG data
  # URLs (well under 100 KB), so 150 KB per image leaves headroom. The accepted
  # request size is derived from these limits so a config that passes validation
  # can never be rejected for being too large (12 x 250 KB used to exceed 2 MB).
  @max_reactions 12
  @max_image_bytes 150_000
  @config_overhead_bytes 64_000
  @csv_bom <<0xEF, 0xBB, 0xBF>>
  @csv_header "timestamp,type,kind,label,content,ip\r\n"

  # --- Client API ---

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  def default_config, do: @default_config

  @doc "Largest POST /api/config body that can hold a valid configuration."
  def max_config_body_bytes, do: @max_reactions * @max_image_bytes + @config_overhead_bytes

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

  @spec broadcast_reaction(map(), String.t()) :: :ok
  def broadcast_reaction(reaction, ip \\ "local") when is_map(reaction) do
    GenServer.cast(__MODULE__, {:broadcast_reaction, reaction, normalize_ip(ip)})
  end

  @spec broadcast_text(String.t(), String.t()) :: :ok
  def broadcast_text(text, ip \\ "local") when is_binary(text) do
    GenServer.cast(__MODULE__, {:broadcast_text, text, normalize_ip(ip)})
  end

  @spec get_logs() :: %{logs: [map()], log_file: String.t() | nil, log_dir: String.t() | nil}
  def get_logs do
    GenServer.call(__MODULE__, :get_logs)
  end

  @spec export_logs_csv() :: {String.t(), String.t()}
  def export_logs_csv do
    GenServer.call(__MODULE__, :export_logs_csv)
  end

  @spec clear_logs() :: :ok
  def clear_logs do
    GenServer.call(__MODULE__, :clear_logs)
  end

  @spec get_stats() :: %{student_count: non_neg_integer(), host_count: non_neg_integer()}
  def get_stats do
    GenServer.call(__MODULE__, :get_stats)
  end

  # --- Server Callbacks ---

  @impl true
  def init(_) do
    {log_dir, log_file, log_io} = init_log_file()

    {:ok,
     %{
       hosts: %{},
       students: %{},
       config: @default_config,
       logs: [],
       log_count: 0,
       log_dir: log_dir,
       log_file: log_file,
       log_io: log_io
     }}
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
  def handle_call(:get_logs, _from, state) do
    reply = %{
      logs: recent_logs(state),
      log_file: state.log_file,
      log_dir: state.log_dir
    }

    {:reply, reply, state}
  end

  @impl true
  def handle_call(:export_logs_csv, _from, state) do
    rows =
      state
      |> recent_logs()
      |> Enum.map(&format_csv_row/1)

    csv = IO.iodata_to_binary([@csv_bom, @csv_header | rows])
    filename = if state.log_file, do: Path.basename(state.log_file), else: "beampop-logs.csv"
    {:reply, {filename, csv}, state}
  end

  @impl true
  def handle_call(:clear_logs, _from, state) do
    {:reply, :ok, %{state | logs: [], log_count: 0}}
  end

  @impl true
  def handle_cast({:broadcast_reaction, reaction, ip}, state) do
    kind = Map.get(reaction, "kind", "emoji")
    value = Map.get(reaction, "value", "")
    label = Map.get(reaction, "label", "")

    if is_binary(value) and value != "" do
      log_content =
        cond do
          kind != "image" -> value
          label != "" -> "[画像] #{label}"
          true -> "[画像]"
        end

      {:noreply,
       publish_event(
         state,
         ip,
         %{type: "reaction", kind: kind, value: value, label: label},
         %{type: "reaction", kind: kind, label: label, content: log_content}
       )}
    else
      {:noreply, state}
    end
  end

  @impl true
  def handle_cast({:broadcast_text, raw_text, ip}, state) do
    max_len = Map.get(state.config, "max_text_length", 40)

    clean_text =
      raw_text
      |> String.replace(~r/[\r\n\t]+/, " ")
      |> String.trim()
      |> String.slice(0, max_len)

    if clean_text != "" do
      {:noreply,
       publish_event(
         state,
         ip,
         %{type: "text", text: clean_text},
         %{type: "text", kind: "comment", label: "コメント", content: clean_text}
       )}
    else
      {:noreply, state}
    end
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

  # Stamps an event with id/timestamps, pushes it to every host overlay and
  # appends the corresponding entry to the session log.
  defp publish_event(state, ip, payload, log_fields) do
    meta = %{
      id: System.unique_integer([:positive]),
      timestamp: System.system_time(:millisecond),
      timestamp_iso: format_local_timestamp(),
      ip: ip
    }

    send_to(Map.keys(state.hosts), Map.merge(payload, meta))
    append_log(state, Map.merge(log_fields, meta))
  end

  defp broadcast_stats(state) do
    send_to(Map.keys(state.hosts), %{type: "stats", student_count: map_size(state.students)})
  end

  defp broadcast_config(state) do
    send_to(Map.keys(state.hosts) ++ Map.keys(state.students), %{
      type: "config",
      config: state.config
    })
  end

  defp send_to(pids, payload) do
    Enum.each(pids, &send(&1, {:send_json, payload}))
  end

  defp sanitize_config(raw) when is_map(raw) do
    raw_reactions = Map.get(raw, "reactions", @default_reactions)

    if not is_list(raw_reactions) do
      {:error, "reactions must be a list"}
    else
      reactions =
        raw_reactions
        |> Enum.take(@max_reactions)
        |> Enum.with_index(1)
        |> Enum.flat_map(fn {item, idx} -> sanitize_reaction_item(item, idx) end)

      if reactions == [] do
        {:error, "at least one valid reaction is required"}
      else
        allow_text = Map.get(raw, "allow_text", true) == true

        max_text_length =
          case Map.get(raw, "max_text_length", 40) do
            n when is_integer(n) and n >= 5 and n <= 300 -> n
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
        "emoji" ->
          byte_size(value) > 0 and byte_size(value) <= 32

        "text" ->
          String.length(value) > 0 and String.length(value) <= 20

        "image" ->
          String.starts_with?(value, "data:image/") and byte_size(value) <= @max_image_bytes

        _ ->
          false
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

  defp normalize_ip(ip) when is_binary(ip) do
    trimmed = String.trim(ip)
    if trimmed == "", do: "unknown", else: trimmed
  end

  defp normalize_ip(_), do: "unknown"

  # The in-memory log is trimmed back to @max_logs only after this many extra
  # entries, so appending stays O(1) instead of copying 2,000 entries per event.
  @log_trim_slack 200

  # Oldest-first view of the newest @max_logs entries.
  defp recent_logs(state), do: state.logs |> Enum.take(@max_logs) |> Enum.reverse()

  defp append_log(state, entry) do
    if state.log_io do
      # The session CSV stays open for the server's lifetime (owned by this
      # process, closed automatically when it exits) instead of being reopened
      # for every reaction.
      _ = :file.write(state.log_io, format_csv_row(entry))
    end

    count = state.log_count + 1

    if count > @max_logs + @log_trim_slack do
      %{state | logs: Enum.take([entry | state.logs], @max_logs), log_count: @max_logs}
    else
      %{state | logs: [entry | state.logs], log_count: count}
    end
  end

  defp init_log_file do
    dir = resolve_log_dir()

    case File.mkdir_p(dir) do
      :ok ->
        {{y, m, d}, {hh, mm, ss}} = :calendar.local_time()

        stamp =
          :io_lib.format("~4..0B-~2..0B-~2..0B_~2..0B~2..0B~2..0B", [y, m, d, hh, mm, ss])
          |> IO.iodata_to_binary()

        file_path = Path.join(dir, "beampop_#{stamp}.csv")

        with {:ok, io} <- :file.open(file_path, [:write, :binary, :raw]),
             :ok <- :file.write(io, [@csv_bom, @csv_header]) do
          Logger.info("BeamPop session log file: #{file_path}")
          {dir, file_path, io}
        else
          {:error, reason} ->
            Logger.warning("Failed to initialize log file #{file_path}: #{inspect(reason)}")
            {dir, nil, nil}
        end

      {:error, reason} ->
        Logger.warning("Failed to create log directory #{dir}: #{inspect(reason)}")
        {nil, nil, nil}
    end
  end

  defp resolve_log_dir do
    case System.get_env("BEAMPOP_LOG_DIR") do
      dir when is_binary(dir) and dir != "" ->
        dir

      _ ->
        Application.get_env(:beampop, :log_dir) || default_log_dir()
    end
  end

  defp default_log_dir do
    base = System.user_home() || File.cwd!()
    Path.join([base, "Documents", "BeamPop", "logs"])
  end

  defp format_local_timestamp do
    {{y, m, d}, {hh, mm, ss}} = :calendar.local_time()

    :io_lib.format("~4..0B-~2..0B-~2..0B ~2..0B:~2..0B:~2..0B", [y, m, d, hh, mm, ss])
    |> IO.iodata_to_binary()
  end

  defp format_csv_row(entry) do
    [
      csv_escape(entry.timestamp_iso),
      ",",
      csv_escape(entry.type),
      ",",
      csv_escape(entry.kind),
      ",",
      csv_escape(entry.label),
      ",",
      csv_escape(entry.content),
      ",",
      csv_escape(entry.ip),
      "\r\n"
    ]
    |> IO.iodata_to_binary()
  end

  @doc false
  # Exposed for tests. Besides RFC 4180 quoting, neutralises spreadsheet formula
  # injection: student comments such as `=HYPERLINK(...)` or `@SUM(...)` would
  # otherwise run as formulas when the instructor opens the CSV in Excel, so a
  # leading = + - @ (or tab / CR) is prefixed with a single quote (OWASP advice).
  def csv_escape(value) do
    str = value |> to_string() |> neutralize_formula()

    if String.contains?(str, [",", "\"", "\n", "\r"]) do
      "\"" <> String.replace(str, "\"", "\"\"") <> "\""
    else
      str
    end
  end

  defp neutralize_formula(<<first, _::binary>> = str) when first in [?=, ?+, ?-, ?@, ?\t, ?\r],
    do: "'" <> str

  defp neutralize_formula(str), do: str
end
