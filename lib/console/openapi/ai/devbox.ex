defmodule Console.OpenAPI.AI.Devbox do
  @moduledoc """
  OpenAPI schema for devboxes.

  A devbox is a sandbox template registered by a cluster's devbox runner, which workbenches attach to start
  instances of.
  """
  use Console.OpenAPI.Base

  defschema List, "A list of devboxes", %{
    type: :object,
    description: "A paginated list of devboxes",
    properties: %{
      data: array_of(Console.OpenAPI.AI.Devbox)
    }
  }

  defschema %{
    type: :object,
    title: "Devbox",
    description: "A sandbox template that workbenches start instances of",
    properties: timestamps(%{
      id: string(description: "Unique identifier for the devbox"),
      name: string(description: "Name of the devbox, unique within its cluster"),
      status: ecto_enum(Console.Schema.Devbox.Status, description: "Status of the devbox runner"),
      image: string(description: "The image instances boot from"),
      template_revision: string(description: "The template revision new instances start from"),
      revision: integer(description: "The number of the template revision new instances start from"),
      daemon_version: string(description: "The devbox-daemon version new and updated instances run"),
      allowed_repositories: array_of(string(), description: "Repositories instances of this devbox may check out"),
      max_instances: integer(description: "The most live instances of this devbox"),
      browser: boolean(description: "Whether instances have a browser"),
      last_heartbeat_at: datetime(description: "When the devbox runner last reported in"),
      cluster_id: string(description: "ID of the cluster the devbox runs on"),
    })
  }
end

defmodule Console.OpenAPI.AI.DevboxInstance do
  @moduledoc """
  OpenAPI schema for devbox instances.
  """
  use Console.OpenAPI.Base

  defschema List, "A list of devbox instances", %{
    type: :object,
    description: "A paginated list of devbox instances",
    properties: %{
      data: array_of(Console.OpenAPI.AI.DevboxInstance)
    }
  }

  defschema %{
    type: :object,
    title: "DevboxInstance",
    description: "A running (or suspended, or ended) sandbox started from a devbox for a workbench",
    properties: timestamps(%{
      id: string(description: "Unique identifier for the instance"),
      name: string(description: "Name of the instance"),
      agent: ecto_enum(Console.Schema.Devbox.AgentType, description: "The instance's default agent"),
      requested_model: string(description: "The model requested for the instance's agent"),
      repositories: array_of(string(), description: "Repositories checked out in the instance"),
      max_running_threads: integer(description: "The most threads that run at once"),
      status: ecto_enum(Console.Schema.DevboxInstance.Status, description: "Lifecycle status of the instance"),
      status_reason: string(description: "Why the instance is in its status"),
      template_revision: string(description: "The template revision the instance runs"),
      daemon_version: string(description: "The devbox-daemon version the instance runs"),
      foreground_state: ecto_enum(Console.Schema.DevboxInstance.ForegroundState, description: "requires_action if any thread needs a person"),
      running_threads: integer(description: "Number of threads running a turn"),
      waiting_threads: integer(description: "Number of threads waiting on a person"),
      keep_awake_until: datetime(description: "When a keep-awake request on the instance ends"),
      awake_since: datetime(description: "When the instance last woke up"),
      started_at: datetime(description: "When the instance started"),
      suspended_at: datetime(description: "When the instance was last suspended"),
      completed_at: datetime(description: "When the instance ended"),
      last_activity_at: datetime(description: "When the instance last did anything"),
      summary: string(description: "An AI-written account of what the instance has been doing"),
      short_summary: string(description: "The summary in one short sentence"),
      workbench_id: string(description: "ID of the workbench the instance belongs to"),
      devbox_id: string(description: "ID of the devbox the instance was started from"),
      snapshot_id: string(description: "ID of the snapshot the instance was restored from, if any"),
      user_id: string(description: "ID of the user who started the instance"),
    })
  }
end

defmodule Console.OpenAPI.AI.DevboxInstanceInput do
  @moduledoc """
  OpenAPI schema for starting a devbox instance.
  """
  use Console.OpenAPI.Base

  defschema %{
    type: :object,
    title: "DevboxInstanceInput",
    description: "Input for starting a devbox instance on a workbench, or restoring one from a snapshot",
    properties: %{
      devbox_id: string(description: "The attached devbox to start (defaults to the snapshot's devbox when restoring)"),
      name: string(description: "Name of the instance"),
      agent: ecto_enum(Console.Schema.Devbox.AgentType, description: "Defaults to the devbox's default agent"),
      model: string(description: "Defaults to the agent's default model"),
      repositories: array_of(string(), description: "Defaults to the workbench's coding repositories allowed on the devbox"),
      max_running_threads: integer(description: "The most threads that run at once"),
    }
  }
end

defmodule Console.OpenAPI.AI.DevboxKeepAwakeInput do
  @moduledoc """
  OpenAPI schema for keeping a devbox instance awake.
  """
  use Console.OpenAPI.Base

  defschema %{
    type: :object,
    title: "DevboxKeepAwakeInput",
    description: "Keeps an instance awake until a time, clamped to the devbox's limits",
    properties: %{
      until: datetime(description: "When the instance may be suspended again"),
    },
    required: [:until]
  }
end

defmodule Console.OpenAPI.AI.DevboxSnapshot do
  @moduledoc """
  OpenAPI schema for devbox snapshots.
  """
  use Console.OpenAPI.Base

  defschema List, "A list of devbox snapshots", %{
    type: :object,
    description: "A paginated list of devbox snapshots",
    properties: %{
      data: array_of(Console.OpenAPI.AI.DevboxSnapshot)
    }
  }

  defschema %{
    type: :object,
    title: "DevboxSnapshot",
    description: "A saved copy of an instance, which new instances can be restored from",
    properties: timestamps(%{
      id: string(description: "Unique identifier for the snapshot"),
      name: string(description: "Name of the snapshot"),
      status: ecto_enum(Console.Schema.DevboxSnapshot.Status, description: "Status of the snapshot"),
      fidelity: ecto_enum(Console.Schema.DevboxInstance.Fidelity, description: "Whether the snapshot keeps memory or only the filesystem"),
      size_bytes: integer(description: "Size of the snapshot in bytes"),
      error: string(description: "Why the snapshot failed, if it did"),
      template_revision: string(description: "The template revision the snapshot was taken at"),
      workbench_id: string(description: "ID of the workbench the snapshot belongs to"),
      devbox_id: string(description: "ID of the devbox the snapshot was taken from"),
      instance_id: string(description: "ID of the instance the snapshot was taken of"),
      user_id: string(description: "ID of the user who took the snapshot"),
    })
  }
end

defmodule Console.OpenAPI.AI.DevboxSnapshotInput do
  @moduledoc """
  OpenAPI schema for taking a devbox snapshot.
  """
  use Console.OpenAPI.Base

  defschema %{
    type: :object,
    title: "DevboxSnapshotInput",
    description: "Input for snapshotting a devbox instance",
    properties: %{
      name: string(description: "Name of the snapshot"),
    }
  }
end

defmodule Console.OpenAPI.AI.DevboxThread do
  @moduledoc """
  OpenAPI schema for devbox threads.
  """
  use Console.OpenAPI.Base

  defschema List, "A list of devbox threads", %{
    type: :object,
    description: "A list of devbox threads",
    properties: %{
      data: array_of(Console.OpenAPI.AI.DevboxThread)
    }
  }

  defschema %{
    type: :object,
    title: "DevboxThread",
    description: "An agent session in a devbox instance, or (as a subagent) one spawned by another",
    properties: timestamps(%{
      id: string(description: "Unique identifier for the thread"),
      session_id: string(description: "The agent's session id, unset while a waiting thread hasn't started"),
      kind: ecto_enum(Console.Schema.DevboxInstanceSession.Kind, description: "Whether this is a thread or a subagent"),
      agent: ecto_enum(Console.Schema.Devbox.AgentType, description: "The thread's agent"),
      title: string(description: "The thread's title"),
      cwd: string(description: "The thread's working directory"),
      worktree_repos: array_of(string(), description: "Repositories the thread has its own worktree of"),
      status: ecto_enum(Console.Schema.DevboxInstanceSession.Status, description: "Status of the thread"),
      stage: string(description: "Where the thread sits in its lifecycle"),
      foreground_state: ecto_enum(Console.Schema.DevboxInstance.ForegroundState, description: "Whether the thread is idle, running, or needs a person"),
      stop_reason: string(description: "Why the thread's last turn stopped"),
      last_activity_at: datetime(description: "When the thread last did anything"),
      instance_id: string(description: "ID of the instance the thread runs in"),
      parent_id: string(description: "For subagents, ID of the thread that spawned it"),
      user_id: string(description: "ID of the user who started the thread"),
    })
  }
end

defmodule Console.OpenAPI.AI.DevboxThreadInput do
  @moduledoc """
  OpenAPI schema for starting a devbox thread.
  """
  use Console.OpenAPI.Base

  defschema %{
    type: :object,
    title: "DevboxThreadInput",
    description: "Input for starting a thread in a devbox instance",
    properties: %{
      agent: ecto_enum(Console.Schema.Devbox.AgentType, description: "Defaults to the instance's agent"),
      model: string(description: "Defaults to the agent's default model"),
      cwd: string(description: "~ or ~/<repository>"),
      worktree_repos: array_of(string(), description: "Repositories to give the thread its own worktree of"),
      title: string(description: "Title of the thread"),
      prompt: string(description: "An optional first prompt"),
    }
  }
end

defmodule Console.OpenAPI.AI.DevboxPromptInput do
  @moduledoc """
  OpenAPI schema for prompting a devbox thread.
  """
  use Console.OpenAPI.Base

  defschema %{
    type: :object,
    title: "DevboxPromptInput",
    description: "A prompt for a devbox thread, queued if its agent is busy",
    properties: %{
      prompt: string(description: "The prompt text"),
      prompt_id: string(description: "A client-chosen id for the prompt; sending the same id again is a no-op"),
    },
    required: [:prompt]
  }
end
