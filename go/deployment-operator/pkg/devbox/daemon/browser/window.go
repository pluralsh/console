package browser

import (
	"context"
	"encoding/json"
	"math"
	"time"

	"github.com/coder/websocket"
)

// The X screen Xvfb starts at when voxl streams it. voxl's dynamic resolution (RandR) can only shrink a screen
// below the size it started at, so this is the largest viewer it follows: room for a HiDPI viewer's screen at
// twice its view.
const (
	maxScreenWidth  = 3840
	maxScreenHeight = 2400
	// maxScale is the largest pixel ratio Chromium renders at for a viewer (SetScale)
	maxScale = 3
	// Chromium's window until a viewer sizes the screen
	initialWindowWidth  = 2560
	initialWindowHeight = 1600
)

// fitWindows sizes every Chromium window to the w x h screen. There's no window manager on the display, so
// windows keep their size when voxl resizes the screen to a viewer's.
func (b *Browser) fitWindows(ctx context.Context, w, h int) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	cdp, err := b.dialCDP(ctx)
	if err != nil {
		return err
	}
	defer cdp.Close()
	b.mu.Lock()
	scale, scaling := b.scale, b.xsettings != nil
	b.mu.Unlock()
	// window bounds are in Chromium's DIPs, screen pixels over its scale
	dw, dh := w, h
	if scaling {
		dw, dh = chromiumScreen(ctx, cdp, w, h, scale)
	}
	pages, err := cdp.pages(ctx)
	if err != nil {
		return err
	}
	windows := map[int]bool{}
	for _, t := range pages {
		var win struct {
			WindowID int `json:"windowId"`
		}
		if err := cdp.call(ctx, "", "Browser.getWindowForTarget", map[string]any{"targetId": t.ID}, &win); err != nil {
			continue
		}
		windows[win.WindowID] = true
	}
	for id := range windows {
		// a maximized or fullscreen window ignores bounds until it's normal again
		if err := cdp.call(ctx, "", "Browser.setWindowBounds", map[string]any{"windowId": id, "bounds": map[string]any{"windowState": "normal"}}, nil); err != nil {
			return err
		}
		// Chromium shrinks a window that would exactly cover the screen by a pixel (so WMs don't take it
		// for fullscreen), leaving a black edge; a pixel past the screen it keeps
		bounds := map[string]any{"left": 0, "top": 0, "width": dw + 1, "height": dh + 1}
		if err := cdp.call(ctx, "", "Browser.setWindowBounds", map[string]any{"windowId": id, "bounds": bounds}, nil); err != nil {
			return err
		}
	}
	b.mu.Lock()
	b.width, b.height, b.fitScale = int32(w), int32(h), scale
	b.mu.Unlock()
	return nil
}

// watchTabs tells the viewer how many tabs Chromium has open, {"t":"tabs","n":N}, as they open and close, so
// the console can show its desktop once the last window is closed. With no window manager, a new window
// opens at its default size, so refit runs as tabs are added.
func (b *Browser) watchTabs(ctx context.Context, viewer *websocket.Conn, refit func()) {
	cdp, err := b.dialCDP(ctx)
	if err != nil {
		b.log.Warn("watch chromium's tabs", "err", err)
		return
	}
	defer cdp.Close()
	created, destroyed := cdp.on("", "Target.targetCreated"), cdp.on("", "Target.targetDestroyed")
	if err := cdp.call(ctx, "", "Target.setDiscoverTargets", map[string]any{"discover": true}, nil); err != nil {
		b.log.Warn("watch chromium's tabs", "err", err)
		return
	}
	last := -1
	for {
		// re-listed after each event, registered before the list, so none is missed
		pages, err := cdp.pages(ctx)
		if err != nil {
			return
		}
		if n := len(pages); n != last {
			if last >= 0 && n > last {
				refit()
			}
			last = n
			data, _ := json.Marshal(map[string]any{"t": "tabs", "n": n})
			if err := viewer.Write(ctx, websocket.MessageText, data); err != nil {
				return
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-cdp.done:
			return
		case <-created:
			created = cdp.on("", "Target.targetCreated")
		case <-destroyed:
			destroyed = cdp.on("", "Target.targetDestroyed")
		}
	}
}

// openWindow opens a blank Chromium window: the viewer's dock, once the last one was closed.
func (b *Browser) openWindow(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	cdp, err := b.dialCDP(ctx)
	if err != nil {
		return err
	}
	defer cdp.Close()
	return cdp.call(ctx, "", "Target.createTarget", map[string]any{"url": "about:blank", "newWindow": true}, nil)
}

// chromiumScreen waits for Chromium to see the w x h screen at scale, which it picks up from X a moment after
// voxl resizes it or xsettingsd changes its DPI, and returns the screen in DIPs. A page's screen size is in
// DIPs whatever its zoom.
func chromiumScreen(ctx context.Context, cdp *cdpClient, w, h int, scale float64) (int, int) {
	dw, dh := int(math.Round(float64(w)/scale)), int(math.Round(float64(h)/scale))
	session, err := visiblePage(ctx, cdp)
	if err != nil {
		return dw, dh
	}
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	for {
		var screen struct {
			Result struct {
				Value []int `json:"value"`
			} `json:"result"`
		}
		err := cdp.call(ctx, session, "Runtime.evaluate", map[string]any{"expression": "[screen.width, screen.height]", "returnByValue": true}, &screen)
		if v := screen.Result.Value; err == nil && len(v) == 2 && abs(v[0]-dw) <= 1 && abs(v[1]-dh) <= 1 {
			return v[0], v[1]
		}
		select {
		case <-ctx.Done():
			return dw, dh
		case <-time.After(50 * time.Millisecond):
		}
	}
}

func abs(n int) int {
	if n < 0 {
		return -n
	}
	return n
}

// screen is the screen size Chromium's windows were last fitted to.
func (b *Browser) screen() (w, h int) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return int(b.width), int(b.height)
}

// sized reports whether Chromium's windows are already w x h at the current scale.
func (b *Browser) sized(w, h int) bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return int(b.width) == w && int(b.height) == h && b.fitScale == b.scale
}

// screenSize reads the geometry from a voxl hello, which voxl sends each viewer again once a resize is applied.
func screenSize(msg []byte) (w, h int, ok bool) {
	var hello struct {
		T string `json:"t"`
		W int    `json:"w"`
		H int    `json:"h"`
	}
	if json.Unmarshal(msg, &hello) != nil || hello.T != "hello" || hello.W <= 0 || hello.H <= 0 {
		return 0, 0, false
	}
	return hello.W, hello.H, true
}
