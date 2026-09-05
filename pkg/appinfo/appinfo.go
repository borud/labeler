// Package appinfo carries build information injected via linker flags.
package appinfo

// Build information. These are set at build time via -ldflags; see the Makefile.
var (
	CommitHash    = "unknown"
	BuildTime     = "unknown"
	TaggedVersion = "unknown"
	BuiltBy       = "unknown"
)

// String returns a one-line summary of the build.
func String() string {
	return TaggedVersion + " (" + CommitHash + ") built " + BuildTime + " by " + BuiltBy
}
