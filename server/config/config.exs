import Config

if config_env() == :test do
  # Tests drive Beampop.Router directly through Plug.Test, so there is no need to
  # bind a real port, and session CSV logs must not land in ~/Documents.
  config :beampop,
    start_http_server: false,
    log_dir: Path.join(System.tmp_dir!(), "beampop-test-logs")
end
