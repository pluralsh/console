defmodule Console.Schema.PodIdentity do
  @moduledoc """
  The Kubernetes identity a deployment operator gave the pods of a workload, as the operator registered it when it created
  the workload (`Console.Federation.Registry`).  It lives on the record of the run it describes, and the run's projected
  service account token is held to exactly this, so the console never has to guess a namespace, service account or pod
  name from conventions shared with the operator.

    * `pod_name` / `pod_prefix` - exactly one: the pod's name, or the prefix (ending in a dash) of the pods a job names
  """
  use Console.Schema.Base

  @primary_key false
  embedded_schema do
    field :namespace,       :string
    field :service_account, :string
    field :pod_name,        :string
    field :pod_prefix,      :string
  end

  # dns-1123: a label for namespaces and service accounts, a subdomain for pod names
  @label ~r/^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$/
  @subdomain ~r/^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$/

  @valid ~w(namespace service_account pod_name pod_prefix)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> validate_required(~w(namespace service_account)a)
    |> validate_format(:namespace, @label)
    |> validate_format(:service_account, @subdomain)
    |> validate_format(:pod_name, @subdomain)
    |> validate_format(:pod_prefix, ~r/^[a-z0-9]([-a-z0-9.]{0,250}[a-z0-9])?-$/)
    |> validate_one_pod_rule()
  end

  defp validate_one_pod_rule(cs) do
    case {get_field(cs, :pod_name), get_field(cs, :pod_prefix)} do
      {n, nil} when is_binary(n) -> cs
      {nil, p} when is_binary(p) -> cs
      _ -> add_error(cs, :pod_name, "exactly one of pod_name and pod_prefix is required")
    end
  end
end
