defmodule ConsoleWeb.GuardianPipeline do
  use Guardian.Plug.Pipeline, otp_app: :console,
                              module: Console.Guardian,
                              error_handler: ConsoleWeb.Plug.AuthErrorHandler

  plug ConsoleWeb.Plugs.Token
  plug Guardian.Plug.VerifySession
  plug Guardian.Plug.VerifyHeader, scheme: "Bearer"
  # plug Guardian.Plug.EnsureAuthenticated
  plug ConsoleWeb.Plugs.LoadResource, allow_blank: true
  plug ConsoleWeb.Plugs.DevboxSignIn
end
