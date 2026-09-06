package labelerd

import (
	"log/slog"
	"os"
)

// setupLogger configures the process-wide logger from the command line
// options.
//
// Libraries in this project take a logger as a dependency; the global default
// is set here, at the application root, so that anything which falls back to it
// still honours the user's choice.
func setupLogger(opt *Options) *slog.Logger {
	level := slog.LevelInfo
	switch opt.LogLevel {
	case "debug":
		level = slog.LevelDebug
	case "warn":
		level = slog.LevelWarn
	case "error":
		level = slog.LevelError
	}

	handlerOptions := &slog.HandlerOptions{Level: level}

	var handler slog.Handler = slog.NewTextHandler(os.Stderr, handlerOptions)
	if opt.LogFormat == "json" {
		handler = slog.NewJSONHandler(os.Stderr, handlerOptions)
	}

	log := slog.New(handler)
	slog.SetDefault(log)
	return log
}
