defmodule Console.AI.Tools.DevboxSummary do
  @moduledoc """
  The structured result of summarizing a devbox instance: a few sentences for its summary shelf, and one short one for
  lists of instances.
  """
  use Ecto.Schema
  import Ecto.Changeset

  embedded_schema do
    field :summary,       :string
    field :short_summary, :string
  end

  @valid ~w(summary short_summary)a

  def changeset(model, attrs) do
    model
    |> cast(attrs, @valid)
    |> validate_required(@valid)
  end

  @json_schema Console.priv_file!("tools/devbox_summary.json") |> Jason.decode!()

  def json_schema(), do: @json_schema
  def name(), do: "plural_devbox_summary"
  def description(), do: "Record the devbox's summary, in a few sentences and in one short one"

  def implement(%__MODULE__{} = summary), do: {:ok, summary}
end
