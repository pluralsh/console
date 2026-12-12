defmodule Console.Schema.ScmConnection do
  use Console.Schema.Base
  alias Console.Schema.EncryptedString
  import Console.Deployments.Git.Utils

  defenum Type,
    github: 0,
    gitlab: 1,
    bitbucket: 2,
    azure_devops: 3,
    bitbucket_datacenter: 4

  schema "scm_connections" do
    field :name,        :string
    field :default,     :boolean
    field :type,        Type
    field :base_url,    :string
    field :api_url,     :string
    field :username,    :string
    field :token,       EncryptedString
    field :dir,         :string, virtual: true
    field :author,      :map, virtual: true
    field :branch,      :string, virtual: true
    field :commit_shas, :map, virtual: true

    embeds_one :github, GithubApp, on_replace: :update do
      field :app_id,          :string
      field :installation_id, :string
      field :private_key,     EncryptedString
    end

    embeds_one :azure, Azure, on_replace: :update do
      field :username,     :string
      field :organization, :string
      field :project,      :string
    end

    embeds_one :bitbucket_datacenter, BitbucketDatacenter, on_replace: :update do
      field :user_slug, :string
    end

    embeds_one :proxy, Proxy, on_replace: :update do
      field :enabled, :boolean, default: true
      field :url,     :string
      field :noproxy, :string
    end

    field :signing_private_key, EncryptedString

    timestamps()
  end

  def default(query \\ __MODULE__), do: from(scm in query, where: scm.default)

  def ordered(query \\ __MODULE__, order \\ [asc: :name]) do
    from(scm in query, order_by: ^order)
  end

  def for_type(query \\ __MODULE__, type) do
    from(scm in query, where: scm.type == ^type)
  end

  @valid ~w(name default type base_url api_url username token signing_private_key)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> validate_length(:name, max: 255)
    |> cast_embed(:github, with: &github_changeset/2)
    |> cast_embed(:proxy, with: &proxy_changeset/2)
    |> cast_embed(:azure, with: &azure_changeset/2)
    |> cast_embed(:bitbucket_datacenter, with: &bitbucket_datacenter_changeset/2)
    |> unique_constraint(:name)
    |> unique_constraint(:default, message: "only one scm connection can be marked default at once")
    |> validate_required([:name, :type])
    |> validate_private_key(:signing_private_key)
    |> validate_credentials()
  end

  defp github_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(app_id installation_id private_key)a)
    |> validate_required(~w(app_id installation_id private_key)a)
    |> validate_private_key(:private_key)
  end

  defp azure_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(username organization project)a)
    |> validate_required(~w(username organization project)a)
  end

  defp bitbucket_datacenter_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(user_slug)a)
    |> validate_required(~w(user_slug)a)
  end

  def proxy_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(enabled url noproxy)a)
    |> validate_required(:url)
  end

  defp validate_credentials(cs) do
    case {get_field(cs, :token), get_field(cs, :type), get_field(cs, :github)} do
      {nil, :github, %{}} -> cs
      {nil, :github, nil} -> add_error(cs, :token, "Must provide either an access token or github app auth for github SCM connections")
      {nil, type, _} -> add_error(cs, :token, "Must provide an access token for #{type} scm connections")
      _ -> cs
    end
  end
end
