defmodule Console.Schema.EncryptedString.Backfill do
  @moduledoc """
  Encrypts secrets that were written in plaintext inside embedded schemas.

  Before `Console.Schema.EncryptedString` existed, `Piazza.Ecto.EncryptedString` fields nested in embeds were stored
  unencrypted in their jsonb column.  This finds every such embed column by walking the schemas, and rewrites the rows
  that still hold a plaintext secret, which re-dumps them through the encrypting type.

  It works a table at a time to keep write volume to the minimum:

    * each table is scanned once, in primary key order, reading the raw jsonb of all its secret columns together
    * a row is only written if it holds a plaintext secret, and then exactly once, covering all of its stale columns
    * rows that are already encrypted are never written

  Embeds can also opt in to copying data from a legacy field into a new encrypted one by exporting `legacy?/1` (given
  the raw json) and `migrate/1` (given the loaded embed).  `Console.Schema.Service.Helm` and
  `Console.Schema.ServiceContext.Secret` do this, writing to new fields rather than re-encrypting in place so older nodes
  never read ciphertext as the value.  The legacy field is kept in step until a follow-up stops dual writing.

  A batch of stale rows is re-read under `FOR UPDATE` and re-checked before it's written, so a concurrent edit is never
  reverted.  It writes with `update_all`, so timestamps, callbacks and pubsub events are untouched, and it's idempotent.
  """
  import Ecto.Query, warn: false
  require Logger
  alias Console.Repo
  alias Console.Schema.EncryptedString

  @batch 500

  @type column :: {atom, [[atom]], module}
  @type target :: {module, [column]}

  @doc "Backfills every embedded secret, returning the number of rows rewritten per schema"
  @spec run(Keyword.t) :: %{module => non_neg_integer}
  def run(opts \\ []) do
    batch = Keyword.get(opts, :batch_size, @batch)
    Keyword.get(opts, :schemas, schemas())
    |> targets()
    |> Map.new(fn {schema, _} = target ->
      count = backfill(target, batch)
      Logger.info "encrypted #{count} #{schema.__schema__(:source)} rows"
      {schema, count}
    end)
  end

  @doc "All schemas backed by a table"
  def schemas() do
    {:ok, mods} = :application.get_key(:console, :modules)
    Enum.filter(mods, fn m ->
      Code.ensure_loaded?(m) and function_exported?(m, :__schema__, 1) and m.__schema__(:source) != nil
    end)
  end

  @doc "The schemas that nest an encrypted field in an embed, with each embed column and the secret paths within it"
  @spec targets([module]) :: [target]
  def targets(schemas) do
    Enum.flat_map(schemas, fn schema ->
      cols = Enum.flat_map(schema.__schema__(:embeds), fn embed ->
        related = schema.__schema__(:embed, embed).related

        case {secret_paths(related, []), legacy?(related)} do
          {[], false} -> []
          {paths, _} -> [{embed, paths, related}]
        end
      end)

      if cols == [], do: [], else: [{schema, cols}]
    end)
  end

  defp legacy?(mod), do: function_exported?(mod, :legacy?, 1) and function_exported?(mod, :migrate, 1)

  defp secret_paths(mod, path) do
    own = for f <- mod.__schema__(:fields), mod.__schema__(:type, f) == EncryptedString, do: path ++ [f]
    kids = Enum.flat_map(mod.__schema__(:embeds), fn e ->
      secret_paths(mod.__schema__(:embed, e).related, path ++ [e])
    end)
    own ++ kids
  end

  defp backfill({schema, cols}, batch), do: scan(schema, cols, batch, nil, 0)

  # Keyset pagination: each page starts after the last primary key of the previous one, so a page never rescans rows
  # (as an offset would) and rows written along the way can't shift the window.
  defp scan(schema, cols, batch, after_id, count) do
    case fetch(schema, cols, batch, after_id) do
      [] -> count
      rows ->
        {last_id, _} = List.last(rows)
        stale = for {id, raws} <- rows, stale_cols(raws, cols) != [], do: id
        scan(schema, cols, batch, last_id, count + rewrite(schema, cols, stale))
    end
  end

  # the raw jsonb of every secret column, read with sql since ecto would load (and decrypt) the embeds
  defp fetch(schema, cols, batch, after_id) do
    {where, params} = if after_id, do: {"WHERE id > $1", [after_id]}, else: {"", []}
    sql = "SELECT id, #{select_cols(schema, cols)} FROM #{table(schema)} #{where} ORDER BY id LIMIT #{batch}"
    query_rows(sql, params)
  end

  defp query_rows(sql, params) do
    %{rows: rows} = Ecto.Adapters.SQL.query!(Repo, sql, params)
    Enum.map(rows, fn [id | raws] -> {id, raws} end)
  end

  defp select_cols(schema, cols), do: Enum.map_join(cols, ", ", fn {col, _, _} -> ~s("#{source(schema, col)}") end)
  defp table(schema), do: ~s("#{schema.__schema__(:source)}")
  defp source(schema, col), do: schema.__schema__(:field_source, col)

  # which of the columns hold a plaintext secret, given each column's raw json in order
  defp stale_cols(raws, cols) do
    Enum.zip(cols, raws)
    |> Enum.filter(fn {{_, paths, mod}, raw} -> plaintext?(raw, paths) or (legacy?(mod) and mod.legacy?(raw)) end)
    |> Enum.map(fn {{col, _, _}, _} -> col end)
  end

  defp rewrite(_, _, []), do: 0
  defp rewrite(schema, cols, ids) do
    {:ok, count} = Repo.transaction(fn ->
      sql = "SELECT id, #{select_cols(schema, cols)} FROM #{table(schema)} WHERE id = ANY($1) ORDER BY id FOR UPDATE"
      locked = query_rows(sql, [ids])
      stale = for {id, raws} <- locked, (stale = stale_cols(raws, cols)) != [], do: {id, stale}

      values = load_values(schema, Enum.flat_map(stale, &elem(&1, 1)) |> Enum.uniq(), Enum.map(stale, &elem(&1, 0)))
      Enum.each(stale, fn {id, stale_cols} ->
        set = Enum.map(stale_cols, & {&1, migrate(cols, &1, values[id][&1])})
        {1, _} = from(r in schema, where: r.id == ^Ecto.UUID.load!(id)) |> Repo.update_all(set: set)
      end)

      length(stale)
    end)
    count
  end

  defp migrate(cols, col, value) do
    {_, _, mod} = List.keyfind(cols, col, 0)
    if legacy?(mod), do: mod.migrate(value), else: value
  end

  # the loaded (decrypted) embeds, keyed by raw primary key
  defp load_values(schema, cols, raw_ids) do
    ids = Enum.map(raw_ids, &Ecto.UUID.load!/1)

    from(r in schema, where: r.id in ^ids, select: map(r, ^[:id | cols]))
    |> Repo.all()
    |> Map.new(fn %{id: id} = row -> {Ecto.UUID.dump!(id), row} end)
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
