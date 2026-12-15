defmodule Console.SecretStore.AWS do
  @moduledoc """
  AWS Secrets Manager via ExAws.  `name` is the secret's name or arn, and its `SecretString` must be a json document.
  The region comes from `SECRET_STORE_REGION`, `AWS_REGION`, or the secret arn.

  Credentials come from the console's ExAws chain (`config/prod.exs`): IRSA web identity through
  `ExAws.STS.AuthCache.AssumeRoleWebIdentityAdapter`, EKS pod identity, then instance roles.
  """
  @behaviour Console.SecretStore.Provider

  @impl true
  def apps(), do: [:ex_aws, :ex_aws_sts, :hackney]

  @impl true
  def fetch(name, opts) do
    with {:ok, region} <- region(name, opts) do
      ExAws.SecretsManager.get_secret_value(name)
      |> ExAws.request(region: region)
      |> case do
        {:ok, %{"SecretString" => secret}} when is_binary(secret) -> {:ok, secret}
        {:ok, _} -> {:error, "secret has no SecretString, binary secrets are not supported"}
        {:error, err} -> {:error, "secrets manager read failed: #{inspect(err)}"}
      end
    end
  end

  @doc false
  def region(name, opts) do
    case {opts[:region], System.get_env("AWS_REGION"), name} do
      {r, _, _} when is_binary(r) and r != "" -> {:ok, r}
      {_, r, _} when is_binary(r) and r != "" -> {:ok, r}
      {_, _, "arn:aws:secretsmanager:" <> rest} -> {:ok, rest |> String.split(":") |> hd()}
      _ -> {:error, "aws region is not set, configure secretStore.region"}
    end
  end
end
