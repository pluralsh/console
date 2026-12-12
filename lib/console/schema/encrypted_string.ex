defmodule Console.Schema.EncryptedString do
  @moduledoc """
  Drop in replacement for `Piazza.Ecto.EncryptedString` that also encrypts when used inside embedded schemas.

  Ecto only calls a custom type's `dump/1` for an embedded field if the type opts in through `embed_as/1`, so a
  plain `Piazza.Ecto.EncryptedString` in an embed is written to the jsonb column in plaintext.  This type opts in,
  and is otherwise identical, so it's safe for top level columns too.

  Reads are adaptive: `load/1` passes values that aren't encrypted through unchanged, so rows written before this
  type was adopted still load, and are encrypted the next time their embed is written (or by
  `Console.Schema.EncryptedString.Backfill`).  Always use this type instead of `Piazza.Ecto.EncryptedString`, there is
  a test enforcing it.
  """
  use Ecto.Type
  alias Piazza.Ecto.EncryptedString

  @header "%ENC%"

  def type(), do: :binary
  def embed_as(_), do: :dump

  def cast(val), do: EncryptedString.cast(val)
  def load(val), do: EncryptedString.load(val)
  def dump(val), do: EncryptedString.dump(val)

  @doc "whether a stored value is already encrypted"
  def encrypted?(val) when is_binary(val), do: String.starts_with?(val, @header)
  def encrypted?(_), do: false
end
