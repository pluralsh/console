defmodule Console.Devboxes.SessionArchive do
  @moduledoc """
  Reads the provider and session id out of an agent run's uploaded session archive.
  """
  alias Console.Schema.AgentRun

  # The manifest is a small JSON document. The rest of the archive is the provider history, which the
  # devbox downloads itself.
  @max_manifest_bytes 1_048_576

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
    with {:ok, content} <- extract_manifest(IO.iodata_to_binary(body)),
         {:ok, decoded} <- Jason.decode(content) do
      {:ok, decoded}
    else
      {:error, reason} when is_binary(reason) -> {:error, reason}
      _ -> {:error, "could not read the session archive"}
    end
  end

  defp extract_manifest(body) do
    case :erl_tar.extract({:binary, body}, [:compressed, :memory, {:files, [~c"manifest.json"]}]) do
      {:ok, [{_, content}]} -> bounded_manifest(IO.iodata_to_binary(content))
      {:ok, []} -> {:error, "session archive has no manifest"}
      _ -> {:error, "could not read the session archive"}
    end
  end

  defp bounded_manifest(content) when byte_size(content) > @max_manifest_bytes,
    do: {:error, "session manifest is too large"}
  defp bounded_manifest(content), do: {:ok, content}
end