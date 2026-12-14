defmodule Console.Schema.StackFile do
  use Console.Schema.Base
  alias Console.Schema.{Stack, StackRun}

  schema "stack_files" do
    field :path,    :string
    field :content, Console.Schema.EncryptedString

    belongs_to :stack, Stack
    belongs_to :run,   StackRun

    timestamps()
  end

  @valid ~w(path content stack_id run_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> foreign_key_constraint(:stack_id)
    |> foreign_key_constraint(:run_id)
    |> validate_required(~w(path content)a)
  end
end
