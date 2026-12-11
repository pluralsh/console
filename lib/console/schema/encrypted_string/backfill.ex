defmodule Console.Schema.EncryptedString.Backfill do
  @moduledoc """
  Encrypts secrets that were written in plaintext inside embedded schemas.

  Before `Console.Schema.EncryptedString` existed, `Piazza.Ecto.EncryptedString` fields nested in embeds were stored
  unencrypted in their jsonb column.  This finds every such embed column by walking the schemas, and rewrites the rows
  that still hold a plaintext secret, which re-dumps them through the encrypting type.  It's idempotent and
  batched by primary key, and rows that are already encrypted are never rewritten.  It writes with `update_all`, so
  timestamps, callbacks and pubsub events are untouched.
  """
  import Ecto.Query, warn: false
  require Logger
  alias Console.Repo
  alias Console.Schema.EncryptedString

  @batch 500

  @type target :: {module, atom, [[atom]]}

  @doc "Backfills every embedded secret, returning the number of rows rewritten per `{schema, column}`"
  @spec run(Keyword.t) :: %{{module, atom} => non_neg_integer}
  def run(opts \\ []) do
    batch = Keyword.get(opts, :batch_size, @batch)
    Keyword.get(opts, :schemas, schemas())
    |> targets()
    |> Map.new(fn {schema, col, _} = target ->
      count = backfill(target, batch)
      Logger.info "encrypted #{count} #{schema.__schema__(:source)}.#{col} rows"
      {{schema, col}, count}
    end)
  end

  @doc "All schemas backed by a table"
  def schemas() do
    {:ok, mods} = :application.get_key(:console, :modules)
    Enum.filter(mods, fn m ->
      Code.ensure_loaded?(m) and function_exported?(m, :__schema__, 1) and m.__schema__(:source) != nil
    end)
  end

  @doc "The `{schema, embed column, secret paths within it}` triples that nest an encrypted field in an embed"
  @spec targets([module]) :: [target]
  def targets(schemas) do
    Enum.flat_map(schemas, fn schema ->
      Enum.flat_map(schema.__schema__(:embeds), fn embed ->
        case secret_paths(schema.__schema__(:embed, embed).related, []) do
          [] -> []
          paths -> [{schema, embed, paths}]
        end
      end)
    end)
  end

  defp secret_paths(mod, path) do
    own = for f <- mod.__schema__(:fields), mod.__schema__(:type, f) == EncryptedString, do: path ++ [f]
    kids = Enum.flat_map(mod.__schema__(:embeds), fn e ->
      secret_paths(mod.__schema__(:embed, e).related, path ++ [e])
    end)
    own ++ kids
  end

  defp backfill({schema, col, paths}, batch), do: backfill(schema, col, paths, batch, nil, 0)

  defp backfill(schema, col, paths, batch, last, count) do
    q = from(r in schema, order_by: r.id, limit: ^batch, select: {r.id, fragment("to_jsonb(?)", field(r, ^col))})
    q = if last, do: from(r in q, where: r.id > ^last), else: q

    case Repo.all(q) do
      [] -> count
      rows ->
        stale = for {id, raw} <- rows, plaintext?(raw, paths), do: id
        rewritten = rewrite(schema, col, paths, stale)
        backfill(schema, col, paths, batch, rows |> List.last() |> elem(0), count + rewritten)
    end
  end

  # Each row is re-read under a row lock and re-checked before it's written.  The column is rewritten wholesale, so
  # without the lock a concurrent edit between the batch scan and the write would be silently reverted, and a row
  # that was encrypted or deleted in the meantime is skipped.
  defp rewrite(schema, col, paths, ids) do
    Enum.count(ids, fn id ->
      {:ok, rewritten?} = Repo.transaction(fn ->
        from(r in schema, where: r.id == ^id, lock: "FOR UPDATE", select: {fragment("to_jsonb(?)", field(r, ^col)), field(r, ^col)})
        |> Repo.one()
        |> case do
          {raw, value} -> plaintext?(raw, paths) && write(schema, id, col, value)
          nil -> false
        end
      end)
      rewritten?
    end)
  end

  defp write(schema, id, col, value) do
    {1, _} = from(r in schema, where: r.id == ^id) |> Repo.update_all(set: [{col, value}])
    true
  end

  @doc "whether the raw (unloaded) json of an embed holds an unencrypted secret at any of the paths"
  def plaintext?(raw, paths), do: Enum.any?(paths, &plaintext_at?(raw, Enum.map(&1, fn p -> to_string(p) end)))

  defp plaintext_at?(nil, _), do: false
  defp plaintext_at?(list, path) when is_list(list), do: Enum.any?(list, &plaintext_at?(&1, path))
  defp plaintext_at?(%{} = map, [field]) do
    case map[field] do
      v when is_binary(v) and v != "" -> !EncryptedString.encrypted?(v)
      _ -> false
    end
  end
  defp plaintext_at?(%{} = map, [key | rest]), do: plaintext_at?(map[key], rest)
  defp plaintext_at?(_, _), do: false
end
