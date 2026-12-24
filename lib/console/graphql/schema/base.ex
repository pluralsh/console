defmodule Console.GraphQl.Schema.Base do
  use Absinthe.Schema.Notation
  import Console.GraphQl.Helpers
  require Logger

  enum :delta do
    value :create
    value :update
    value :delete
  end

  enum :direction do
    value :before
    value :after
  end

  enum :sort_direction do
    value :asc
    value :desc
  end

  object :metric_result do
    # unix seconds; saved alert points carry datetimes, live query results numbers
    field :timestamp, :long, resolve: fn
      %{timestamp: %DateTime{} = ts}, _, _ -> {:ok, DateTime.to_unix(ts)}
      %{timestamp: %NaiveDateTime{} = ts}, _, _ -> {:ok, DateTime.from_naive!(ts, "Etc/UTC") |> DateTime.to_unix()}
      %{timestamp: ts}, _, _ when is_number(ts) -> {:ok, ceil(ts)}
      _, _, _ -> {:ok, nil}
    end
    field :value,     :string
  end

  object :log_stream do
    field :stream, :map
    field :values, list_of(:metric_result)
  end

  defmacro __using__(_) do
    quote do
      use Absinthe.Schema.Notation
      use Absinthe.Relay.Schema.Notation, :modern
      import Absinthe.Resolution.Helpers
      import Console.GraphQl.Schema.Helpers
      import Console.GraphQl.Schema.Base
      alias Console.Graphql.Middleware.Nested
      alias Console.Middleware.{Authenticated, AdminRequired, Rbac, Feature, ClusterAuthenticated, Scope, VectorStoreEnabled, SudoRequired}
    end
  end

  defmacro timestamps() do
    quote do
      field :inserted_at, :datetime
      field :updated_at, :datetime
    end
  end

  defmacro delta(type) do
    delta_type = :"#{type}_delta"
    quote do
      object unquote(delta_type) do
        field :delta, :delta
        field :payload, unquote(type)
      end
    end
  end

  defmacro ecto_enum(name, module) do
    module = Macro.expand(module, __CALLER__)
    values = module.__enum_map__()
             |> Enum.map(fn {key, _} ->
                quote do
                  value unquote(key)
                end
             end)
    quote do
      enum unquote(name) do
        unquote(values)
      end
    end
  end

  defmacro key_func(name, type, key) do
    quote do
      field unquote(name), unquote(type), resolve: fn
        obj, _, _ -> {:ok, Map.get(obj, unquote(key))}
      end
    end
  end

  defmacro service_authorized(perm) do
    quote do
      arg :service_id, :id
      middleware Console.Middleware.CdAuthenticated, perm: unquote(perm)
    end
  end

  defmacro cluster_authorized(perm) do
    quote do
      arg :cluster_id, :id
      middleware Console.Middleware.CdAuthenticated, perm: unquote(perm)
    end
  end

  defmacro hybrid_authorized(perm) do
    quote do
      arg :service_id, :id
      arg :cluster_id, :id
      middleware Console.Middleware.CdAuthenticated, perm: unquote(perm)
    end
  end

  defmacro datetime_func(name, key) do
    quote do
      field unquote(name), :datetime, resolve: fn
        %{unquote(key) => val}, _, _ when is_binary(val) -> Timex.parse(val, "{ISO:Extended}")
        %{unquote(key) => %{} = val}, _, _ -> {:ok, val}
        _, _, _ -> {:ok, nil}
      end
    end
  end

  defmacro enum_from_list(name, m, f, a) do
    module = Macro.expand(m, __CALLER__)
    values = apply(module, f, a) |> Enum.map(fn key ->
      quote do
        value unquote(key)
      end
    end)

    quote do
      enum unquote(name) do
        unquote(values)
      end
    end
  end

  def filter_loader(dataloader, func) when is_function(dataloader, 3) and is_function(func, 3) do
    fn parent, args, res ->
      dataloader.(parent, args, res)
      |> filter_loaded(&func.(parent, &1, res))
    end
  end

  # dataloader returns a middleware tuple until the batch is loaded, so the filter has to wrap its callback
  defp filter_loaded({:middleware, Absinthe.Middleware.Dataloader = mod, {loader, callback}}, filter),
    do: {:middleware, mod, {loader, &filter_loaded(callback.(&1), filter)}}
  defp filter_loaded({:ok, result}, filter) do
    case filter.(result) do
      {:ok, _} = ok -> ok
      {:error, _} = err -> err
      res -> {:ok, res}
    end
  end
  defp filter_loaded(other, _), do: other

  def safe_resolver(fun) when is_function(fun, 2) do
    fn args, ctx ->
      try do
        case fun.(args, ctx) do
          {:ok, res} -> {:ok, res}
          {:error, %Ecto.Changeset{} = cs} -> {:error, resolve_changeset(cs)}
          {:error, _, %{"message" => msg}} -> {:error, msg}
          error -> error
        end
      rescue
        error ->
          case Console.GraphQl.Exception.error(error) do
            {code, msg} when code >= 500 ->
              Exception.format(:error, error, __STACKTRACE__) |> Logger.error()
              {:error, msg}
            {_, msg} -> {:error, msg}
          end
      end
    end
  end

  defmacro safe_resolve(func) do
    quote do
      resolve safe_resolver(unquote(func))
    end
  end
end
