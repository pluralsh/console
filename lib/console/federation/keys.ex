defmodule Console.Federation.Keys do
  @moduledoc """
  JWKS handling for cluster federation: sanitizing uploaded key sets and verifying service account jwts against them.

  Uploaded keys are untrusted input, so only public RSA (2048+ bit) and EC (P-256/P-384) signing keys with a `kid`
  are accepted, in a bounded number, and anything carrying private key material is rejected outright.
  """
  alias Console.Schema.ClusterFederation

  @max_keys 64
  @allowed_algs ["RS256", "ES256", "ES384"]
  @private_params ~w(d p q dp dq qi oth k)
  @min_rsa_bits 2048
  @allowed_curves ["P-256", "P-384"]
  # kubernetes projected tokens default to 1h, so anything lasting more than this isn't one we mint trust from
  @max_token_ttl 2 * 60 * 60
  @skew 60

  @type key :: map

  @doc "The most tokens we'll accept are valid for, in seconds"
  def max_token_ttl(), do: @max_token_ttl

  @doc """
  Validates an uploaded JWKS, returning its public keys as a normalized, sorted list
  """
  @spec sanitize(map) :: {:ok, [key]} | {:error, binary}
  def sanitize(%{"keys" => [_ | _] = keys}) when length(keys) <= @max_keys do
    keys
    |> Enum.reduce_while({:ok, []}, fn key, {:ok, acc} ->
      case sanitize_key(key) do
        {:ok, key} -> {:cont, {:ok, [key | acc]}}
        {:error, _} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, keys} -> unique_kids(Enum.sort_by(keys, & &1["kid"]))
      err -> err
    end
  end
  def sanitize(%{"keys" => keys}) when is_list(keys) and length(keys) > @max_keys,
    do: {:error, "a jwks can contain at most #{@max_keys} keys"}
  def sanitize(_), do: {:error, "jwks must contain at least one key"}

  # the apiserver can list the very same key more than once (kubernetes is handed it through several key files), which
  # is harmless.  Only two different keys claiming one kid is refused, since a token would verify against either.
  defp unique_kids(keys) do
    keys = Enum.uniq(keys)

    case Enum.uniq_by(keys, & &1["kid"]) do
      ^keys -> {:ok, keys}
      _ ->
        dups = keys |> Enum.frequencies_by(& &1["kid"]) |> Enum.filter(fn {_, n} -> n > 1 end) |> Enum.map(&elem(&1, 0))
        {:error, "jwks key ids must be unique, but different keys share #{Enum.join(dups, ", ")}"}
    end
  end

  defp sanitize_key(%{"kid" => kid, "kty" => kty} = key) when is_binary(kid) and kid != "" and byte_size(kid) <= 256 do
    with :ok <- no_private(key),
         :ok <- check_use(key),
         :ok <- check_alg(key),
         :ok <- check_kty(kty, key) do
      {:ok, Map.take(key, ~w(kid kty alg use n e crv x y))}
    end
  end
  defp sanitize_key(_), do: {:error, "every jwks key needs a kid and kty"}

  defp no_private(key) do
    case Enum.any?(@private_params, &Map.has_key?(key, &1)) do
      true -> {:error, "jwks must only contain public keys"}
      false -> :ok
    end
  end

  defp check_use(%{"use" => use}) when use != "sig", do: {:error, "jwks keys must be signing keys"}
  defp check_use(_), do: :ok

  defp check_alg(%{"alg" => alg}) when alg not in @allowed_algs, do: {:error, "unsupported jwks key algorithm #{alg}"}
  defp check_alg(_), do: :ok

  defp check_kty("RSA", %{"n" => n, "e" => e}) when is_binary(n) and is_binary(e) do
    with {:ok, bin} <- Base.url_decode64(n, padding: false),
         true <- byte_size(bin) * 8 >= @min_rsa_bits do
      :ok
    else
      _ -> {:error, "rsa keys must be at least #{@min_rsa_bits} bits"}
    end
  end
  defp check_kty("EC", %{"crv" => crv, "x" => x, "y" => y}) when crv in @allowed_curves and is_binary(x) and is_binary(y), do: :ok
  defp check_kty(kty, _), do: {:error, "unsupported jwks key type #{kty}"}

  @doc """
  A stable digest of a key list, used by operators to detect jwks changes cheaply: `hex(sha256(sorted kids joined by ","))`.
  Kubernetes derives kids from the key material, and the digest is only ever a change hint (key material is only
  trusted from signed publishes), so it covers the kids alone and is trivial to reproduce in other languages.
  """
  @spec digest([key]) :: binary
  def digest(keys) do
    keys
    |> Enum.map(& &1["kid"])
    |> Enum.sort()
    |> Enum.join(",")
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  @doc """
  The keys of a federation which may currently verify tokens: its current keys, plus retiring ones until they expire
  """
  @spec verifying_keys(ClusterFederation.t, DateTime.t) :: [key]
  def verifying_keys(%ClusterFederation{trusted_keys: keys}, now \\ DateTime.utc_now()) do
    keys
    |> Enum.filter(&usable?(&1, now))
    |> Enum.map(& &1["jwk"])
  end

  defp usable?(%{"state" => "current"}, _), do: true
  defp usable?(%{"state" => "retiring", "retire_at" => at}, now) do
    case DateTime.from_iso8601(at) do
      {:ok, dt, _} -> DateTime.compare(dt, now) == :gt
      _ -> false
    end
  end
  defp usable?(_, _), do: false

  @doc """
  Verifies a jwt against a key list, returning its claims.  Checks the signature (only with the key named by its `kid`),
  `exp`/`nbf`/`iat`, that its lifetime is bounded, and that it was issued for `aud`.
  """
  @spec verify(binary, [key], binary, DateTime.t) :: {:ok, map} | {:error, binary}
  def verify(token, keys, aud, now \\ DateTime.utc_now()) when is_binary(token) do
    with {:ok, kid} <- peek_kid(token),
         {:ok, jwk} <- find_key(keys, kid),
         {:ok, claims} <- verify_signature(token, jwk),
         :ok <- check_times(claims, DateTime.to_unix(now)),
         :ok <- check_aud(claims, aud) do
      {:ok, claims}
    end
  end

  defp peek_kid(token) do
    with [_, _, _] <- String.split(token, "."),
         {:ok, %{"kid" => kid}} when is_binary(kid) <- peek_header(token) do
      {:ok, kid}
    else
      _ -> {:error, "invalid token"}
    end
  end

  defp peek_header(token) do
    {:ok, token |> JOSE.JWS.peek_protected() |> Jason.decode!()}
  rescue
    _ -> :error
  end

  defp find_key(keys, kid) do
    case Enum.find(keys, & &1["kid"] == kid) do
      %{} = key -> {:ok, key}
      _ -> {:error, "unknown signing key"}
    end
  end

  defp verify_signature(token, jwk) do
    case JOSE.JWT.verify_strict(JOSE.JWK.from_map(jwk), @allowed_algs, token) do
      {true, %JOSE.JWT{fields: claims}, _} -> {:ok, claims}
      _ -> {:error, "invalid token signature"}
    end
  rescue
    _ -> {:error, "invalid token signature"}
  end

  defp check_times(%{"exp" => exp, "iat" => iat} = claims, now)
      when is_integer(exp) and is_integer(iat) do
    cond do
      exp <= now - @skew -> {:error, "token expired"}
      iat > now + @skew -> {:error, "token issued in the future"}
      exp - iat > @max_token_ttl -> {:error, "token lifetime too long"}
      is_integer(claims["nbf"]) and claims["nbf"] > now + @skew -> {:error, "token not yet valid"}
      true -> :ok
    end
  end
  defp check_times(_, _), do: {:error, "token must carry exp and iat"}

  defp check_aud(%{"aud" => aud}, expected) when is_binary(aud), do: aud_match(aud == expected)
  defp check_aud(%{"aud" => auds}, expected) when is_list(auds), do: aud_match(expected in auds)
  defp check_aud(_, _), do: {:error, "token audience mismatch"}

  defp aud_match(true), do: :ok
  defp aud_match(false), do: {:error, "token audience mismatch"}

  @doc """
  The pod and service account a kubernetes projected token is bound to, or an error if it isn't a pod-bound token
  """
  @spec bound_identity(map) :: {:ok, %{namespace: binary, service_account: binary, pod: binary, pod_uid: binary | nil}} | {:error, binary}
  def bound_identity(%{"sub" => "system:serviceaccount:" <> rest, "kubernetes.io" => %{} = k8s}) do
    with %{"namespace" => ns, "serviceaccount" => %{"name" => sa}, "pod" => %{"name" => pod} = pod_info}
           when is_binary(ns) and is_binary(sa) and is_binary(pod) <- k8s,
         true <- rest == "#{ns}:#{sa}" do
      {:ok, %{namespace: ns, service_account: sa, pod: pod, pod_uid: pod_info["uid"]}}
    else
      _ -> {:error, "token is not bound to a pod"}
    end
  end
  def bound_identity(_), do: {:error, "token is not a kubernetes service account token"}
end
