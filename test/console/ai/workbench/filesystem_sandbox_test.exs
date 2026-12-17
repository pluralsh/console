defmodule Console.AI.Workbench.FilesystemSandboxTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.PseudoFS
  alias Console.AI.Tools.Workbench.Codemode

  @tenant "a8c4f0e2-2b5e-4d3a-9a77-0d0b6f3c9f10"

  setup :set_mimic_global

  # sandbox runs check the workbench's current file action modes
  setup do
    {:ok, workbench: insert(:workbench, id: @tenant)}
  end

  test "csv and yaml helpers return python values in the sandbox" do
    stub(PseudoFS, :enabled?, fn -> true end)
    stub(PseudoFS, :read_text, fn
      @tenant, "/clusters.csv" -> {:ok, "name,score\nmgmt,92\nprod\n"}
      @tenant, "/values.yaml" -> {:ok, "replicas: 2\nimage: {tag: v1}\n---\nkind: Service\n"}
    end)

    python = """
    data = read_csv("/workbench/clusters.csv")
    docs = read_yaml("/workbench/values.yaml")
    {
      "names": [r["name"] for r in data["rows"]],
      "missing": data["rows"][1]["score"] is None,
      "truncated": data["truncated"],
      "tag": docs[0]["image"]["tag"],
      "replicas": docs[0]["replicas"] + 1,
      "kinds": [d.get("kind") for d in docs],
    }
    """

    {:ok, out} = Codemode.implement(%Codemode{tools: [], python: python, workbench_id: @tenant})
    assert %{"result" => result} = Jason.decode!(out)
    assert result == %{
      "names" => ["mgmt", "prod"],
      "missing" => true,
      "truncated" => false,
      "tag" => "v1",
      "replicas" => 3,
      "kinds" => [nil, "Service"]
    }
  end

  test "the sandbox raises PermissionError for file actions the job doesn't allow" do
    stub(PseudoFS, :enabled?, fn -> true end)
    stub(PseudoFS, :read_text, fn @tenant, "/notes.md" -> {:ok, "keep me"} end)
    reject(PseudoFS, :unlink, 2)
    reject(PseudoFS, :write_text, 3)

    python = """
    from pathlib import Path
    results = {"read": Path("/workbench/notes.md").read_text()}
    for name, action in [
      ("unlink", lambda: Path("/workbench/notes.md").unlink()),
      ("write", lambda: Path("/workbench/notes.md").write_text("gone")),
    ]:
      try:
        action()
        results[name] = "allowed"
      except PermissionError as e:
        results[name] = "denied"
    results
    """

    read_only = %Codemode{tools: [], python: python, workbench_id: @tenant, file_updates: false}
    {:ok, out} = Codemode.implement(read_only)
    assert Jason.decode!(out)["result"] == %{"read" => "keep me", "unlink" => "denied", "write" => "denied"}
  end

  test "jobs build their sandbox from their file action modes" do
    alias Console.Schema.WorkbenchJob

    defaults = Codemode.new(%WorkbenchJob{workbench_id: @tenant})
    assert defaults.file_updates
    refute defaults.file_deletes

    job = %WorkbenchJob{workbench_id: @tenant, modes: %WorkbenchJob.Modes{filesystem: %WorkbenchJob.Modes.Filesystem{update: false, delete: true}}}
    codemode = Codemode.new(job)
    refute codemode.file_updates
    assert codemode.file_deletes

    # a workbench restricted after the job was prompted caps its updates from the next sandbox call, but not the deletes
    # the job chose for itself
    restricted = %Console.Schema.Workbench{modes: %WorkbenchJob.Modes{filesystem: %WorkbenchJob.Modes.Filesystem{update: false}}}
    capped = Codemode.new(%{job | workbench: restricted, modes: %WorkbenchJob.Modes{filesystem: %WorkbenchJob.Modes.Filesystem{update: true, delete: true}}})
    refute capped.file_updates
    assert capped.file_deletes

    stub(PseudoFS, :enabled?, fn -> true end)
    description = Codemode.description(codemode)
    assert description =~ "File updates are turned off"
    assert description =~ "File deletes are allowed"
    assert Codemode.description(defaults) =~ "File deletes are turned off"
  end

  test "turning file updates off on the workbench reaches a sandbox built while they were on, but not the job's deletes", %{workbench: workbench} do
    alias Console.Schema.WorkbenchJob
    stub(PseudoFS, :enabled?, fn -> true end)
    reject(PseudoFS, :write_text, 3)
    expect(PseudoFS, :unlink, fn @tenant, "/notes.md" -> :ok end)

    workbench =
      workbench
      |> Ecto.Changeset.change()
      |> Ecto.Changeset.put_embed(:modes, %{filesystem: %{update: true, delete: true}})
      |> Console.Repo.update!()

    job = %WorkbenchJob{
      workbench_id: workbench.id,
      workbench: workbench,
      modes: %WorkbenchJob.Modes{filesystem: %WorkbenchJob.Modes.Filesystem{update: true, delete: true}}
    }
    codemode = Codemode.new(job)
    assert codemode.file_updates and codemode.file_deletes

    # turned off mid-investigation, after the agent built its sandbox tool
    workbench
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.put_embed(:modes, %{filesystem: %{update: false, delete: false}})
    |> Console.Repo.update!()

    python = """
    from pathlib import Path
    results = {}
    for name, action in [
      ("write", lambda: Path("/workbench/notes.md").write_text("x")),
      ("unlink", lambda: Path("/workbench/notes.md").unlink()),
    ]:
      try:
        action()
        results[name] = "allowed"
      except PermissionError:
        results[name] = "denied"
    results
    """

    {:ok, out} = Codemode.implement(%{codemode | python: python})
    # deletes were the job's own choice, the workbench's setting only being their default
    assert Jason.decode!(out)["result"] == %{"write" => "denied", "unlink" => "allowed"}
  end
end
