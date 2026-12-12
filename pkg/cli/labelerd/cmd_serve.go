package labelerd

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"os/signal"
	"syscall"
	"time"

	"github.com/borud/labeler/pkg/api"
	"github.com/borud/labeler/pkg/raster"
	"github.com/borud/labeler/pkg/store/sqlitestore"
	"github.com/borud/labeler/pkg/web"
)

// shutdownGrace is how long in-flight requests have to finish when the server
// is asked to stop. A render is fast; anything still running after this is
// stuck.
const shutdownGrace = 10 * time.Second

type serveCmd struct {
	Listen      string `kong:"help='address to listen on',default=':8080',short='l'"`
	FrontendDir string `kong:"help='serve the frontend from this directory instead of the embedded copy'"`
}

func (c *serveCmd) Run(opt *Options) error {
	log := setupLogger(opt)

	db, err := sqlitestore.Create(opt.Database)
	if err != nil {
		return err
	}
	defer db.Close()

	fonts, err := raster.NewFontSet()
	if err != nil {
		return err
	}
	if err := fonts.LoadDir(opt.FontDir); err != nil {
		return err
	}

	frontend, err := web.Handler(c.FrontendDir)
	if err != nil {
		return err
	}

	// Take the port before saying so. Listening inside the goroutine logged
	// "listening" first and then failed to bind, which reads as a server that
	// started and died rather than one that never got its port.
	listener, err := net.Listen("tcp", c.Listen)
	if err != nil {
		return fmt.Errorf("serve: %w", err)
	}

	server := &http.Server{
		Handler:           api.New(db, fonts, frontend, log).Routes(),
		ReadHeaderTimeout: 10 * time.Second,
	}

	// Stop on the first interrupt but leave the second one alone, so that a
	// server wedged in shutdown can still be killed from the same terminal.
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	log.Info("listening", "addr", listener.Addr().String(), "database", opt.Database, "fonts", fonts.Families())

	errs := make(chan error, 1)
	go func() {
		errs <- server.Serve(listener)
	}()

	select {
	case err := <-errs:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return fmt.Errorf("serve: %w", err)

	case <-ctx.Done():
		log.Info("shutting down")
		stop()

		shutdownCtx, cancel := context.WithTimeout(context.Background(), shutdownGrace)
		defer cancel()

		if err := server.Shutdown(shutdownCtx); err != nil {
			return fmt.Errorf("shutdown: %w", err)
		}
		return nil
	}
}
