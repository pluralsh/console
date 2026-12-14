package main

import (
	"context"
	"errors"
	"fmt"
	"os"

	"k8s.io/klog/v2"

	"github.com/pluralsh/console/go/deployment-operator/cmd/harness/args"
	"github.com/pluralsh/console/go/deployment-operator/internal/helpers"
	"github.com/pluralsh/console/go/deployment-operator/pkg/client"
	"github.com/pluralsh/console/go/deployment-operator/pkg/federation"
	"github.com/pluralsh/console/go/deployment-operator/pkg/harness/controller"
	"github.com/pluralsh/console/go/deployment-operator/pkg/harness/environment"
	internalerrors "github.com/pluralsh/console/go/deployment-operator/pkg/harness/errors"
	"github.com/pluralsh/console/go/deployment-operator/pkg/harness/exec"
	"github.com/pluralsh/console/go/deployment-operator/pkg/harness/signals"
	"github.com/pluralsh/console/go/deployment-operator/pkg/harness/sink"
	"github.com/pluralsh/console/go/deployment-operator/pkg/log"
	"github.com/pluralsh/console/go/deployment-operator/pkg/websocket"
)

func main() {
	klog.V(log.LogLevelDefault).InfoS("starting harness", "version", environment.Version)

	// the run exchanges its projected service account token for the token it talks to the console with
	run := federation.NewLeaf(args.ConsoleUrl(), federation.KindStackRun, args.StackRunID(), args.TokenFile())
	consoleClient := client.NewWithSource(args.ConsoleUrl(), run)
	fetchClient := helpers.Fetch(
		helpers.FetchWithTokenSource(run),
		helpers.FetchToDir(args.WorkingDir()),
	)
	proxy := startProxyOrDie(run)
	ctx := signals.NewCancelableContext(
		signals.SetupSignalHandler(signals.ExitCodeTerminated),
		signals.NewConsoleSignal(consoleClient, args.StackRunID(), cancellationSocket(run)),
	)

	opts := []controller.Option{
		controller.WithStackRun(args.StackRunID()),
		controller.WithConsoleClient(consoleClient),
		controller.WithProxy(proxy),
		// the state backend's credential, which the proxy replaces with the run's current token
		controller.WithConsoleToken(federation.Placeholder),
		controller.WithConsoleURL(args.ConsoleUrl()),
		controller.WithFetchClient(fetchClient),
		controller.WithWorkingDir(args.WorkingDir()),
		controller.WithSinkOptions(
			sink.WithThrottle(args.LogFlushFrequency()),
			sink.WithBufferSizeLimit(args.LogFlushBufferSize()),
		),
		controller.WithExecOptions(
			exec.WithTimeout(args.Timeout()),
		),
	}

	ctrl, err := controller.NewStackRunController(opts...)
	if err != nil {
		handleFatalError(err)
	}

	if err = ctrl.Start(ctx); err != nil {
		handleFatalError(err)
	}
}

// cancellationSocket subscribes to the cluster's agent notifications so cancellation is pushed
// rather than polled. A nil socket falls back to polling only.
func cancellationSocket(tokens federation.TokenSource) websocket.Socket {
	socket, err := websocket.NewClosedWithSource(args.StackRunID(), args.ConsoleUrl(), tokens)
	if err != nil {
		klog.ErrorS(err, "could not create console websocket, falling back to polling for cancellation")
		return nil
	}

	if err := socket.Join(); err != nil {
		klog.ErrorS(err, "could not join console websocket, will retry while polling for cancellation")
	}

	return socket
}

func handleFatalError(err error) {
	switch {
	case errors.Is(err, internalerrors.ErrTimeout):
		klog.ErrorS(err, "timed out waiting for stack run step to complete", "timeout", args.Timeout())
		os.Exit(signals.ExitCodeTimeout.Int())
	case errors.Is(err, internalerrors.ErrRemoteCancel):
		klog.ErrorS(err, "stack run has been cancelled")
		os.Exit(signals.ExitCodeCancel.Int())
	case errors.Is(err, internalerrors.ErrTerminated):
		klog.ErrorS(err, "stack run has been terminated")
		os.Exit(signals.ExitCodeTerminated.Int())
	case errors.Is(err, internalerrors.ErrUnauthenticated):
		klog.ErrorS(err, "console authentication failed, rotate or replace the console token and restart the harness job")
		os.Exit(signals.ExitCodeOther.Int())
	}

	klog.ErrorS(err, "stack run failed")
	os.Exit(signals.ExitCodeOther.Int())
}

// startProxyOrDie starts the loopback proxy the run's terraform state backend reaches the console through.  The backend's
// credential is static for the whole run, but the run's own token is short lived, so the proxy supplies it, see
// StackRun.UseProxyForState.  Nothing else is pointed at it.
func startProxyOrDie(run federation.TokenSource) *federation.Proxy {
	proxy, err := federation.NewProxy(args.ConsoleUrl(), run, nil)
	if err == nil {
		err = proxy.Start(context.Background())
	}
	if err != nil {
		handleFatalError(fmt.Errorf("could not start the console proxy: %w", err))
	}
	return proxy
}
