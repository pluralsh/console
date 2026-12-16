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

  describe "strip_stale_thinking/2" do
    alias ReqLLM.{Context, Message}
    alias ReqLLM.Message.{ContentPart, ReasoningDetails}

    defp ctx() do
      Context.new([
        Context.user("hi"),
        %Message{
          role: :assistant,
          content: [ContentPart.thinking("hmm"), ContentPart.text("answer")],
          reasoning_details: [%ReasoningDetails{text: "hmm", signature: "sig", provider: :anthropic}]
        }
      ])
    end

    test "it drops thinking from adaptive claude models" do
      {:ok, model} = ReqLLM.model("amazon-bedrock:us.anthropic.claude-opus-4-7")

      if ReqLLM.ModelHelpers.adaptive_thinking_required?(model) do
        %Context{messages: [_, msg]} = Base.strip_stale_thinking(ctx(), model)
        assert msg.reasoning_details == nil
        assert Enum.map(msg.content, & &1.type) == [:text]
      end
    end

    test "it leaves other models alone" do
      {:ok, model} = ReqLLM.model("openai:gpt-4o")
      assert Base.strip_stale_thinking(ctx(), model) == ctx()
    end
  end
end
