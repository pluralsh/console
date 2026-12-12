defmodule ConsoleWeb do
  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, views, channels and so on.

  This can be used in your application as:

      use ConsoleWeb, :controller
      use ConsoleWeb, :view

  The definitions below will be executed for every view,
  controller, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define any helper function in modules
  and import those modules here.
  """

  def controller do
    quote do
      use Phoenix.Controller,
        formats: [html: "View", json: "View"],
        layouts: [html: {ConsoleWeb.LayoutView, :app}]

      import Plug.Conn
      use Gettext, backend: ConsoleWeb.Gettext
      alias ConsoleWeb.Router.Helpers, as: Routes

      # scoped workloads can only reach the actions allowed for them, see the plug
      plug ConsoleWeb.Plugs.WorkloadGuard
    end
  end

  def view do
    quote do
      use Phoenix.View,
        root: "lib/console_web/templates",
        namespace: ConsoleWeb

      # Import convenience functions from controllers
      import Phoenix.Controller, only: [get_flash: 1, get_flash: 2, view_module: 1]

      import Phoenix.HTML

      import ConsoleWeb.ErrorHelpers
      use Gettext, backend: ConsoleWeb.Gettext
      alias ConsoleWeb.Router.Helpers, as: Routes
    end
  end

  def router do
    quote do
      use Phoenix.Router
      import Plug.Conn
      import Phoenix.Controller
    end
  end

  def channel do
    quote do
      use Phoenix.Channel, log_join: :debug, log_handle_in: false
      use Gettext, backend: ConsoleWeb.Gettext
    end
  end

  def api_controller do
    quote do
      use Phoenix.Controller, formats: []
      use Oaskit.Controller
      import ConsoleWeb.Controllers.Base
      import Console.Services.Base, only: [when_ok: 2]
      alias Console.{OpenAPI, Repo, Schema}
      alias ConsoleWeb.Plugs.Scope
      require Logger

      use Gettext, backend: ConsoleWeb.Gettext

      import Plug.Conn

      plug ConsoleWeb.Plugs.WorkloadGuard
      plug Oaskit.Plugs.ValidateRequest

      action_fallback ConsoleWeb.FallbackController
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
