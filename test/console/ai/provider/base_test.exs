defmodule Console.AI.Provider.BaseTest do
  use ExUnit.Case, async: true
  alias Console.AI.Provider.Base

  describe "reqllm_messages/1" do
    test "it json encodes non-string tool results like sql rows" do
      row = ["plrl-dev", "gp2", 10, 100, nil]

      %ReqLLM.Context{messages: [%ReqLLM.Message{role: :tool, content: [part]}]} =
        Base.reqllm_messages([{:tool, [row]}])

      assert Jason.decode!(part.text) == [row]
    end
  end

  describe "default_effort/2" do
    test "it defaults claude models with adaptive thinking to medium effort" do
      for spec <- ~w(anthropic:claude-sonnet-5-5 anthropic:claude-haiku-5-5 amazon-bedrock:anthropic.claude-sonnet-5-5) do
        {:ok, model} = ReqLLM.model(spec)
        assert Base.default_effort([], model)[:reasoning_effort] == :medium
      end
    end

    test "it keeps an explicit effort" do
      {:ok, model} = ReqLLM.model("anthropic:claude-sonnet-5-5")
      assert Base.default_effort([reasoning_effort: :high], model)[:reasoning_effort] == :high
    end

    test "it leaves older claude and other models alone" do
      for spec <- ~w(anthropic:claude-sonnet-4-6 anthropic:claude-haiku-4-5 openai:gpt-5.6-terra) do
        {:ok, model} = ReqLLM.model(spec)
        refute Keyword.has_key?(Base.default_effort([], model), :reasoning_effort)
      end
    end
  end

  describe "strip_stale_thinking/3" do
    alias ReqLLM.{Context, Message}
    alias ReqLLM.Message.{ContentPart, ReasoningDetails}

    defp ctx(metadata \\ %{}) do
      Context.new([
        Context.user("hi"),
        %Message{
          role: :assistant,
          content: [ContentPart.thinking("hmm"), ContentPart.text("answer")],
          reasoning_details: [%ReasoningDetails{text: "hmm", signature: "sig", provider: :anthropic}],
          metadata: metadata
        }
      ])
    end

    defp tool(name), do: ReqLLM.Tool.new!(name: name, description: "a tool", parameter_schema: [], callback: fn _ -> {:ok, "ok"} end)

    defp adaptive_model() do
      {:ok, model} = ReqLLM.model("amazon-bedrock:us.anthropic.claude-opus-5-5")
      assert ReqLLM.ModelHelpers.adaptive_thinking_required?(model)
      model
    end

    test "it keeps thinking generated under the same tools" do
      fingerprint = Base.tools_fingerprint(tools: [tool("a"), tool("b")])
      context = ctx(%{"console_tools_fingerprint" => fingerprint})

      assert Base.strip_stale_thinking(context, adaptive_model(), fingerprint) == context
    end

    test "it drops thinking generated under different tools" do
      old = Base.tools_fingerprint(tools: [tool("a")])
      new = Base.tools_fingerprint(tools: [tool("a"), tool("b")])
      refute old == new

      %Context{messages: [_, msg]} =
        Base.strip_stale_thinking(ctx(%{"console_tools_fingerprint" => old}), adaptive_model(), new)

      assert msg.reasoning_details == nil
      assert Enum.map(msg.content, & &1.type) == [:text]
    end

    test "it drops thinking with no recorded tools" do
      fingerprint = Base.tools_fingerprint(tools: [tool("a")])
      %Context{messages: [_, msg]} = Base.strip_stale_thinking(ctx(), adaptive_model(), fingerprint)
      assert msg.reasoning_details == nil
    end

    test "it drops raw thinking blocks but keeps server tool blocks" do
      search = %{"type" => "server_tool_use", "id" => "srvtoolu_01", "name" => "tool_search_tool_bm25", "input" => %{}}

      context =
        Context.new([
          Context.user("hi"),
          %Message{
            role: :assistant,
            content: [
              ContentPart.thinking("first"),
              %ContentPart{type: :provider_block, data: search},
              %ContentPart{type: :provider_block, data: %{"type" => "thinking", "thinking" => "second", "signature" => "s"}},
              %ContentPart{type: :provider_block, data: %{"type" => "redacted_thinking", "data" => "xyz"}},
              ContentPart.text("answer")
            ],
            reasoning_details: [%ReasoningDetails{text: "first", signature: "sig", provider: :anthropic}]
          }
        ])

      %Context{messages: [_, msg]} = Base.strip_stale_thinking(context, adaptive_model(), "fingerprint")

      assert msg.reasoning_details == nil
      assert [%ContentPart{type: :provider_block, data: ^search}, %ContentPart{type: :text}] = msg.content
    end

    test "it leaves other models alone" do
      {:ok, model} = ReqLLM.model("openai:gpt-4o")
      assert Base.strip_stale_thinking(ctx(), model, "x") == ctx()
    end

    test "it recognizes thinking signature errors" do
      assert Base.thinking_signature_error?(%ReqLLM.Error.API.Request{
        status: 400,
        reason: "messages.1.content.0: Invalid `signature` in `thinking` block."
      })

      refute Base.thinking_signature_error?(%ReqLLM.Error.API.Request{status: 400, reason: "max_tokens too large"})
    end
  end

  describe "native tool search" do
    test "it detects claude models that support it" do
      for m <- ~w(claude-opus-4-5-20251101 us.anthropic.claude-opus-5-5 anthropic.claude-sonnet-4-6 claude-haiku-4-5),
        do: assert(Base.native_tool_search_model?(m), m)

      for m <- ~w(claude-sonnet-4-20250514 anthropic.claude-3-7-sonnet-20250219-v1:0 claude-opus-4-1 gpt-4o),
        do: refute(Base.native_tool_search_model?(m), m)
    end

    test "vertex claude requests carry the search tool and deferred tools" do
      {:ok, model} = ReqLLM.model(%{provider: :google_vertex, id: "claude-opus-4-7"})
      opts = [plural: [%Console.AI.Tools.EnableTools{}, %Console.AI.Tools.ToolSearch{enabled: Console.AI.Chat.EnabledTools.new([])}], deferred: ["tool_search"]]

      {:ok, req} =
        ReqLLM.Providers.GoogleVertex.prepare_request(
          :chat,
          model,
          ReqLLM.Context.new([ReqLLM.Context.user("hi")]),
          [project_id: "p", region: "us-east5", access_token: "t", tools: Base.tools(opts)] ++ Base.tool_search_opts(opts)
        )

      [search, enable, deferred] = encoded_tools(req)
      assert search["type"] == "tool_search_tool_bm25_20251119"
      refute Map.has_key?(enable, "defer_loading")
      assert deferred["defer_loading"] == true
    end

    test "azure claude requests carry the search tool and deferred tools" do
      {:ok, model} = ReqLLM.model(%{provider: :azure, id: "claude-opus-4-7"})
      opts = [plural: [%Console.AI.Tools.EnableTools{}, %Console.AI.Tools.ToolSearch{enabled: Console.AI.Chat.EnabledTools.new([])}], deferred: ["tool_search"]]

      {:ok, req} =
        ReqLLM.Providers.Azure.prepare_request(
          :chat,
          model,
          ReqLLM.Context.new([ReqLLM.Context.user("hi")]),
          [base_url: "https://example.openai.azure.com/openai", api_key: "k", deployment: "claude", tools: Base.tools(opts)] ++ Base.tool_search_opts(opts)
        )

      [search, enable, deferred] = encoded_tools(req)
      assert search["type"] == "tool_search_tool_bm25_20251119"
      refute Map.has_key?(enable, "defer_loading")
      assert deferred["defer_loading"] == true
    end

    test "azure only enables tool search for claude models" do
      assert Console.AI.Azure.tool_search?(%Console.AI.Azure{model: "claude-opus-4-7"}, [])
      refute Console.AI.Azure.tool_search?(%Console.AI.Azure{model: "gpt-4.1"}, [])
    end

    test "vertex only enables tool search for claude models" do
      assert Console.AI.Vertex.tool_search?(%Console.AI.Vertex{model: "anthropic/claude-opus-4-7"}, [])
      refute Console.AI.Vertex.tool_search?(%Console.AI.Vertex{model: "gemini-2.5-pro"}, [])
    end

    test "it marks deferred tools and enables tool search" do
      opts = [plural: [%Console.AI.Tools.EnableTools{}, %Console.AI.Tools.ToolSearch{enabled: Console.AI.Chat.EnabledTools.new([])}], deferred: ["tool_search"]]
      [enable, search] = Base.tools(opts)

      assert ReqLLM.Tool.provider_options(enable, :anthropic) == %{}
      assert ReqLLM.Tool.provider_options(search, :anthropic) == %{defer_loading: true}
      assert Base.tool_search_opts(opts) == [tool_search: %{variant: :bm25}]
      assert Base.tool_search_opts([]) == []
    end

    for {endpoint, auth, path} <- [
          {:runtime, [access_key_id: "a", secret_access_key: "b"], "/invoke"},
          {:mantle, [api_key: "k"], "/anthropic/v1/messages"}
        ] do
      @endpoint endpoint
      @auth auth
      @path path

      test "bedrock #{endpoint} requests carry the search tool and deferred tools" do
        {:ok, model} = ReqLLM.model("amazon-bedrock:us.anthropic.claude-opus-5-5")
        opts = [plural: [%Console.AI.Tools.EnableTools{}, %Console.AI.Tools.ToolSearch{enabled: Console.AI.Chat.EnabledTools.new([])}], deferred: ["tool_search"]]

        {:ok, req} =
          ReqLLM.Providers.AmazonBedrock.prepare_request(
            :chat,
            model,
            ReqLLM.Context.new([ReqLLM.Context.user("hi")]),
            [region: "us-east-1", endpoint: @endpoint, tools: Base.tools(opts)] ++ @auth ++ Base.tool_search_opts(opts)
          )

        assert String.ends_with?(req.url.path, @path)
        body = req.body |> IO.iodata_to_binary() |> Jason.decode!()
        [search, enable, deferred] = body["tools"]
        assert search["type"] == "tool_search_tool_bm25_20251119"
        refute Map.has_key?(enable, "defer_loading")
        assert deferred["defer_loading"] == true
      end
    end
  end

  # runs the request steps, which encode the body, against an adapter capturing the request
  defp encoded_tools(%Req.Request{} = request) do
    test = self()

    request =
      Req.Request.append_request_steps(request, capture: fn request ->
        send(test, {:body, request.body})
        {request, RuntimeError.exception("captured")}
      end)

    Req.Request.run_request(%{request | response_steps: [], error_steps: []})
    assert_received {:body, body}
    body |> IO.iodata_to_binary() |> Jason.decode!() |> Map.get("tools")
  end
end
