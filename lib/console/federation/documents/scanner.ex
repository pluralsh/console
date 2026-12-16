defmodule Console.Federation.Documents.Scanner do
  @moduledoc false

  @doc "The root fields of a document's operation"
  def root_fields(document) when is_binary(document) do
    with {:ok, body} <- operation_body(document),
      do: {:ok, scan_roots(body, 0, [], nil)}
  end

  # the selection set of the document's operation, the first top level `{ ... }` before any fragment definition
  defp operation_body(document) do
    case :binary.match(document, "{") do
      {start, _} ->
        rest = binary_part(document, start + 1, byte_size(document) - start - 1)
        {:ok, rest}
      :nomatch -> :error
    end
  end

  # collects the field names at depth 0 of a selection set, skipping arguments, aliases and nested selections
  defp scan_roots(<<"}", _::binary>>, 0, acc, pending), do: Enum.reverse(push(acc, pending))
  defp scan_roots(<<"{", rest::binary>>, depth, acc, pending), do: scan_roots(rest, depth + 1, push_at(acc, pending, depth), nil)
  defp scan_roots(<<"}", rest::binary>>, depth, acc, _), do: scan_roots(rest, depth - 1, acc, nil)
  defp scan_roots(<<"(", rest::binary>>, depth, acc, pending), do: scan_roots(skip_args(rest, 1), depth, push_at(acc, pending, depth), nil)
  defp scan_roots(<<":", rest::binary>>, depth, acc, _), do: scan_roots(rest, depth, acc, nil)
  # a spread hides which fields it selects, so a document with one at the root never matches a scope
  defp scan_roots(<<"...", rest::binary>>, 0, acc, _), do: scan_roots(rest, 0, ["..." | acc], nil)
  defp scan_roots(<<c, rest::binary>>, depth, acc, pending) when c in ~c"_" or c in ?a..?z or c in ?A..?Z or c in ?0..?9,
    do: scan_roots(rest, depth, acc, (pending || "") <> <<c>>)
  defp scan_roots(<<_, rest::binary>>, depth, acc, pending), do: scan_roots(rest, depth, push_at(acc, pending, depth), nil)
  defp scan_roots(<<>>, _, acc, pending), do: Enum.reverse(push(acc, pending))

  # an identifier followed by `:` is an alias, which `scan_roots` drops by resetting on `:`, so only a name which is
  # followed by something else at depth 0 is a field
  defp push_at(acc, pending, 0), do: push(acc, pending)
  defp push_at(acc, _, _), do: acc

  defp push(acc, nil), do: acc
  defp push(acc, name), do: [name | acc]

  defp skip_args(<<")", rest::binary>>, 1), do: rest
  defp skip_args(<<")", rest::binary>>, n), do: skip_args(rest, n - 1)
  defp skip_args(<<"(", rest::binary>>, n), do: skip_args(rest, n + 1)
  defp skip_args(<<_, rest::binary>>, n), do: skip_args(rest, n)
  defp skip_args(<<>>, _), do: <<>>
end
