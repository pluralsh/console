defmodule Console.Schema.FederatedCredential do
  use Console.Schema.Base
  alias Console.Schema.User

  # where the keys verifying a credential's tokens come from: its issuer's discovery document (the default, for public
  # issuers), the management cluster's own apiserver (`Console.Federation.Mgmt`), or keys set on the credential itself
  defenum JwksSource, discovery: 0, kubernetes: 1, static: 2

  schema "federated_credentials" do
    field :issuer, :string
    field :aud, :string
    field :claims_like, :map
    field :scopes, {:array, :string}
    # the credential the console controller of this console's management cluster authenticates with as console@plural.sh
    field :mgmt,            :boolean, default: false
    field :jwks_source,     JwksSource, default: :discovery
    field :jwks,            {:array, :map}
    field :jwks_fetched_at, :utc_datetime_usec

    # a service account of a kubernetes cluster, whose tokens this credential is for.  The keys verifying them are read
    # from the cluster's apiserver through KAS, see `Console.Federation.Kubernetes`
    embeds_one :kubernetes, Kubernetes, on_replace: :update do
      field :cluster_id,      :binary_id
      field :namespace,       :string
      field :service_account, :string
    end

    belongs_to :user, User

    timestamps()
  end

  def for_issuer(query \\ __MODULE__, issuer) do
    from(f in query, where: f.issuer == ^issuer)
  end

  def mgmt(query \\ __MODULE__) do
    from(f in query, where: f.mgmt)
  end

  def not_mgmt(query \\ __MODULE__) do
    from(f in query, where: not f.mgmt)
  end

  def kubernetes(query \\ __MODULE__) do
    from(f in query, where: not is_nil(f.kubernetes) and not f.mgmt)
  end

  def not_kubernetes(query \\ __MODULE__) do
    from(f in query, where: is_nil(f.kubernetes))
  end

  def for_user(query \\ __MODULE__, user_id) do
    from(f in query, where: f.user_id == ^user_id)
  end

  @doc """
  Whether `token_aud` satisfies this credential's expected audience.

  `aud` is optional. When it is unset, any audience is accepted so existing
  credentials keep working. When it is set, the token audience must be that
  value, or a list containing it. oidcc's own audience check is not sufficient:
  the exchange path has to pass a client id, and deriving it from the token's
  own `aud` makes that check pass for every audience.
  """
  def audience_allowed?(%__MODULE__{aud: expected}, token_aud)
      when is_binary(expected) and expected != "" do
    aud_includes?(token_aud, expected)
  end
  def audience_allowed?(%__MODULE__{}, _), do: true

  def allow?(%__MODULE__{claims_like: %{} = conditions}, %{} = claims) do
    Enum.all?(conditions, fn {k, v} ->
      with {:ok, val} <- Map.fetch(claims, k),
           {:ok, re} <- compile_claim(v) do
        claim_matches?(re, val)
      else
        _ -> false
      end
    end)
  end
  def allow?(_, _), do: false

  # claim regexes must match the entire value. The raw pattern is compiled first so unbalanced
  # input like `a)|(?:b` can't close the wrapping group and escape the anchors.
  defp compile_claim(pattern) when is_binary(pattern) do
    with {:ok, _} <- Regex.compile(pattern),
      do: Regex.compile("\\A(?:#{pattern})\\z")
  end
  defp compile_claim(_), do: {:error, :invalid}

  # list claims (eg kubernetes' `"aud": ["plural"]`) match if any of their values do
  defp claim_matches?(re, vals) when is_list(vals), do: Enum.any?(vals, &claim_matches?(re, &1))
  defp claim_matches?(re, val) when is_binary(val), do: Regex.match?(re, val)
  defp claim_matches?(re, val) when is_number(val) or is_boolean(val),
    do: Regex.match?(re, to_string(val))
  defp claim_matches?(_, _), do: false

  defp aud_includes?(aud, expected) when is_binary(aud), do: aud == expected
  defp aud_includes?(auds, expected) when is_list(auds), do: Enum.member?(auds, expected)
  defp aud_includes?(_, _), do: false

  @valid ~w(issuer aud claims_like scopes user_id jwks_source jwks)a
  @required ~w(issuer claims_like scopes user_id)a

  # until the console has read it from the cluster
  @placeholder_issuer "kubernetes:cluster"

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> cast_embed(:kubernetes, with: &kubernetes_changeset/2)
    |> kubernetes_defaults()
    |> foreign_key_constraint(:user_id)
    |> validate_required(@required)
    |> validate_claims()
    |> validate_jwks()
  end

  defp kubernetes_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(cluster_id namespace service_account)a)
    |> validate_required(~w(cluster_id namespace service_account)a)
    |> validate_format(:namespace, ~r/^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$/)
    |> validate_format(:service_account, ~r/^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$/)
  end

  # a credential for a service account is verified with its cluster's keys, and for that account only, whatever else
  # is asked of its claims.  Its issuer is the cluster's, which the console reads the first time it is used.
  defp kubernetes_defaults(cs) do
    case get_field(cs, :kubernetes) do
      %{namespace: ns, service_account: sa} when is_binary(ns) and is_binary(sa) ->
        sub = Regex.escape("system:serviceaccount:#{ns}:#{sa}")

        cs
        |> put_change(:jwks_source, :kubernetes)
        # none means the user's own permissions, which is what a NamespaceCredentials' federation asks for, and the
        # controller's client leaves an empty list out of what it sends
        |> put_change(:scopes, get_field(cs, :scopes) || [])
        |> put_change(:claims_like, Map.put(get_field(cs, :claims_like) || %{}, "sub", sub))
        # whatever was read from a cluster before is forgotten, it may not be this one
        |> put_change(:issuer, @placeholder_issuer)
        |> put_change(:jwks, nil)
        |> put_change(:jwks_fetched_at, nil)
      _ -> cs
    end
  end

  @doc "The issuer of a credential whose cluster the console hasn't read yet"
  def placeholder_issuer(), do: @placeholder_issuer

  @doc "The keys and issuer the console read from a cluster for a credential, which is all it may change of one"
  def keys_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(issuer jwks jwks_fetched_at)a)
    |> validate_required(~w(issuer jwks)a)
  end

  @doc "Only the console itself manages its management credential and the keys it caches"
  def mgmt_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(issuer aud claims_like scopes user_id jwks_source jwks jwks_fetched_at)a)
    |> put_change(:mgmt, true)
    |> foreign_key_constraint(:user_id)
    |> unique_constraint(:mgmt, name: :federated_credentials_mgmt_index)
    |> validate_required(~w(issuer claims_like user_id jwks_source)a)
  end

  # bring your own keys, for issuers which publish no discovery document the console can reach
  defp validate_jwks(cs) do
    case {get_field(cs, :jwks_source), get_field(cs, :jwks)} do
      {:static, [_ | _] = keys} ->
        case Console.Federation.Keys.sanitize(%{"keys" => keys}) do
          {:ok, keys} -> put_change(cs, :jwks, keys)
          {:error, msg} -> add_error(cs, :jwks, msg)
        end
      {:static, _} -> add_error(cs, :jwks, "is required when the keys are static")
      {:kubernetes, _} ->
        case get_field(cs, :kubernetes) do
          nil -> add_error(cs, :jwks_source, "kubernetes keys are only for a credential with a kubernetes service account")
          _ -> cs
        end
      _ -> cs
    end
  end

  defp validate_claims(cs) do
    case get_change(cs, :claims_like) do
      claims when map_size(claims) > 0 ->
        Enum.reduce_while(claims, cs, fn
          {k, v}, acc when is_binary(v) ->
            case compile_claim(v) do
              {:ok, _} -> {:cont, acc}
              {:error, {err, _}} when is_binary(err) ->
                {:halt, add_error(acc, :claims_like, "#{k} must map to a valid regex: #{err}")}
              _ -> {:halt, add_error(acc, :claims_like, "#{k} must map to a valid regex")}
            end
          {k, _v}, acc -> {:halt, add_error(acc, :claims_like, "#{k} must be a map of strings")}
        end)
      _ -> cs
    end
  end
end
