defmodule Console.AI.Tools.Workbench.Codemode do
  use Console.AI.Tools.Workbench.Base
  alias Console.AI.Tools.Workbench.OutputType
  alias Console.AI.Tools.Workbench.Output
  alias Console.AI.Tool
  alias Console.Schema.{Workbench, WorkbenchJob}
  alias Console.AI.Workbench.{Filesystem, SandboxPool}

  require EEx

  @max_output_bytes 100_000
  @max_runtime_ms :timer.minutes(1)
  @max_wait_ms :timer.minutes(2)

  embedded_schema do
    field(:tools, {:array, :map}, virtual: true)
    field(:policies, {:array, :map}, virtual: true)
    field(:workbench_id, :binary_id, virtual: true)
    field(:max_memory, :integer, virtual: true)
    field(:python, :string)
  end

  @doc "Builds the sandbox tool for a job, applying its workbench's sandbox limits"
  @spec new(WorkbenchJob.t, keyword) :: %__MODULE__{}
  def new(%WorkbenchJob{workbench_id: wid} = job, attrs \\ []) do
    struct(__MODULE__, Keyword.merge([tools: [], workbench_id: wid, max_memory: max_memory(job)], attrs))
  end

  defp max_memory(%WorkbenchJob{workbench: %Workbench{} = workbench}), do: Workbench.sandbox_memory(workbench)
  defp max_memory(_), do: Workbench.sandbox_memory(nil)

  def name(_), do: "python_sandbox"
  def description(%__MODULE__{tools: tools, workbench_id: wid}) do
    code_mode_prompt(
      tools: tools || [],
      filesystem: Filesystem.enabled?(wid),
      fs_root: Filesystem.root(),
      uploads: Filesystem.virtual(Filesystem.uploads())
    )
  end

  @json_schema Console.priv_file!("tools/workbench/codemode.json") |> Jason.decode!()

  def json_schema(_), do: @json_schema

  def changeset(model, attrs) do
    model
    |> cast(attrs, [:python])
    |> validate_required([:python])
  end

  def implement(%__MODULE__{tools: tools, policies: policies, python: python, workbench_id: wid} = codemode) do
    SandboxPool.run(fn ->
      ExMonty.Sandbox.run(
        python,
        [
          functions: Map.merge(build_funcs(tools, policies), fs_funcs(wid)),
          mounts: mounts(),
          callback_timeout: @max_runtime_ms,
          limits: %{
            # execution-time budget (always enforced)
            max_duration_secs: 60.0,
            # per-workbench memory limit, see Workbench.sandbox_memory/1
            max_memory: codemode.max_memory || Workbench.sandbox_memory(nil),
            # call stack depth limit
            max_recursion_depth: 100
          }
        ] ++ fs_os(wid)
      )
    end, @max_wait_ms)
    |> case do
      {:ok, result, stdo} ->
        Output.json(
          %{result: ExMonty.Elixirable.to_elixir(result), stdout: stdo},
          "return fewer fields or summarize the result",
          @max_output_bytes
        )

      {:error, :busy} ->
        {:error, "The python sandbox is at capacity, try again shortly or proceed without it"}

      {:error, err} ->
        {:error, "Failed to execute Python code: #{inspect(err)}"}
    end
  end

  defp build_funcs(tools, policies) do
    Map.new(tools, fn tool ->
      {Tool.name(tool), fn args, kwargs -> exec_tool(arguments(args, kwargs), tool, policies) end}
    end)
  end

  defp arguments([], kwargs) when is_map(kwargs), do: {:ok, kwargs}

  defp arguments([arguments], kwargs) when is_map(arguments) and kwargs == %{},
    do: {:ok, arguments}

  defp arguments(_, _),
    do:
      {:error, :value_error, "tool arguments must be keyword arguments or a single dictionary"}

  defp exec_tool({:error, type, message}, _, _), do: {:error, type, message}

  defp exec_tool({:ok, args}, tool, policies) do
    with {:ok, impl} <- Tool.policy(tool, args, policies),
         {:ok, parsed} <- Tool.validate(impl, args),
         {:ok, res} <- Tool.implement(impl, parsed) do
      {:ok, OutputType.convert(tool, res)}
    else
      {:error, err} ->
        {:error, :value_error, "Failed to execute tool: #{Tool.name(tool)}: #{inspect(err)}"}
    end
  end

  defp fs_funcs(wid) do
    case Filesystem.enabled?(wid) do
      true -> Filesystem.functions(wid)
      false -> %{}
    end
  end

  defp fs_os(wid) do
    case Filesystem.enabled?(wid) do
      true -> [os: Filesystem.os(wid)]
      false -> []
    end
  end

  defp mounts() do
    ExMonty.Mount.new!()
    |> ExMonty.Mount.add!("/scratch", System.tmp_dir!(), :overlay)
  end

  EEx.function_from_file(
    :defp,
    :code_mode_prompt,
    Console.priv_filename(["prompts", "workbench", "codemode.md.eex"]),
    [:assigns]
  )
end
