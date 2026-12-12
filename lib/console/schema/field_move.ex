defmodule Console.Schema.FieldMove do
  @moduledoc """
  Routes a logical attribute into a new storage field of an embedded schema, for fields being moved to
  `Console.Schema.EncryptedString` without ever re-encrypting them in place (older nodes would read the ciphertext as
  the value).

  Callers keep using the old attribute name as the input.  A write puts the value in the new field, and, while
  `@dual_write` is on, keeps the old field in step with it.  Older nodes only know the old field, so they must keep
  reading the right value until every node is on the new code.  Once they're gone, a follow-up release turns dual
  writing off (clearing the old field on write, and a backfill nulling the ones already stored).  A write only happens
  if it actually changes the value, so reconciling unchanged data never rewrites a record.  When attrs are copied from an existing record both keys are present, and a new
  value under the old key wins over the copied new key, which only stands in when no value was given.
  """

  # Keep true until no node still reads the old fields, see above
  @dual_write true

  @doc "rewrites `attrs` so a changed value lands in `new` (and `old` too while dual writing), and an unchanged one is dropped"
  @spec route(map, atom, atom, term) :: map
  def route(%{} = attrs, old, new, current) do
    case {fetch(attrs, old), fetch(attrs, new)} do
      {{:ok, v}, _} when is_binary(v) -> apply_value(attrs, old, new, current, v)
      {_, {:ok, v}} when is_binary(v) -> apply_value(attrs, old, new, current, v)
      {{:ok, nil}, _} -> apply_value(attrs, old, new, current, nil)
      _ -> drop(attrs, [old, new])
    end
  end
  def route(attrs, _, _, _), do: attrs

  defp apply_value(attrs, old, new, current, val) do
    attrs = drop(attrs, [old, new])

    case val == current do
      true -> attrs
      false -> put(attrs, new, val) |> put(old, legacy_value(val))
    end
  end

  defp legacy_value(val) do
    if @dual_write, do: val, else: nil
  end

  defp fetch(attrs, key) do
    case attrs do
      %{^key => v} -> {:ok, v}
      _ -> Map.fetch(attrs, Atom.to_string(key))
    end
  end

  defp drop(attrs, keys), do: Map.drop(attrs, keys ++ Enum.map(keys, &Atom.to_string/1))

  # the attrs keep whichever key style the caller used, mixing them makes `cast` raise
  defp put(attrs, key, val) do
    case Enum.any?(Map.keys(attrs), &is_binary/1) do
      true -> Map.put(attrs, Atom.to_string(key), val)
      false -> Map.put(attrs, key, val)
    end
  end
end
