// Command labelerd serves the label designer.
package main

import (
	"fmt"
	"os"

	"github.com/alecthomas/kong"

	"github.com/borud/labeler/pkg/cli/labelerd"
)

// opt are the parsed command line options.
var opt labelerd.Options

func main() {
	ktx := kong.Parse(&opt,
		kong.Description("Design and print labels for TSPL thermal printers."),
		kong.UsageOnError(),
		kong.ConfigureHelp(kong.HelpOptions{
			Compact:             true,
			NoExpandSubcommands: true,
		}),
	)

	if err := ktx.Run(&opt); err != nil {
		fmt.Printf("\nError: %v\n\n", err)
		os.Exit(1)
	}
}
