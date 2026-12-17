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

    defp tool(name), do: ReqLLM.Tool.new!(name: name, description: "a tool", parameter_schema: [], callback: {Base, :noop})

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
end
