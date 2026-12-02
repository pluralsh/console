defmodule Console.Devboxes.SessionArchive do
  @moduledoc """
  Reads the provider and session id out of an agent run's uploaded session archive.
  """
  alias Console.Schema.AgentRun

  @spec manifest(AgentRun.t) :: {:ok, map} | {:error, term}
  def manifest(%AgentRun{upload: %{session: %{file_name: name} = file} = upload}) when is_binary(name) and name != "" do
    with url when is_binary(url) <- Console.Uploads.url({file, upload}, :original, signed: true),
         {:ok, %Req.Response{status: 200, body: body}} <- Req.get(url, decode_body: false, retry: false),
         {:ok, decoded} <- read_manifest(body) do
      session_fields(decoded, url)
    else
      nil -> {:error, "could not sign the agent session download"}
      {:ok, %Req.Response{status: status}} -> {:error, "could not download the agent session (#{status})"}
      {:error, reason} when is_binary(reason) -> {:error, reason}
      {:error, reason} -> {:error, "could not read the agent session (#{inspect(reason)})"}
    end
  end
  def manifest(_), do: {:error, "this agent run has no session to import"}

  defp session_fields(%{"provider" => provider, "session" => %{"id" => id}}, url)
       when is_binary(provider) and provider != "" and is_binary(id) and id != "" do
    {:ok, %{provider: provider, session_id: id, url: url}}
  end
  defp session_fields(%{"session" => %{"id" => id}}, _) when is_binary(id) and id != "",
    do: {:error, "session archive has no provider"}
  defp session_fields(_, _), do: {:error, "session archive has no session id"}

  defp read_manifest(body) do
    path = Path.join(System.tmp_dir!(), "agent-session-#{Ecto.UUID.generate()}.tar.gz")
    File.write!(path, IO.iodata_to_binary(body))

    try do
      with {:ok, files} <- :erl_tar.extract(String.to_charlist(path), [:compressed, :memory]),
           {_, content} <- manifest_file(files),
           {:ok, decoded} <- Jason.decode(IO.iodata_to_binary(content)) do
        {:ok, decoded}
      else
        nil -> {:error, "session archive has no manifest"}
        _ -> {:error, "could not read the session archive"}
      end
    after
      File.rm(path)
    end
  end

  defp manifest_file(files) do
    Enum.find(files, fn {name, _} -> to_string(name) == "manifest.json" end)
  end
end