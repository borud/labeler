package tspld

import (
	"context"
	"fmt"
	"os"

	"github.com/borud/tspl/pkg/raster"
	"github.com/borud/tspl/pkg/store/sqlitestore"
	"github.com/borud/tspl/pkg/tspl"
)

// renderCmd renders a stored label without going through the server.
//
// It exists mostly to make the rendering pipeline inspectable from a terminal:
// when a label prints wrong, being able to produce the exact PNG and the exact
// byte stream separately is what tells you which half is at fault.
type renderCmd struct {
	Label  string `kong:"arg,help='label id to render'"`
	Output string `kong:"help='file to write',default='label.png',short='o'"`
	Scale  int    `kong:"help='magnification, 1 dot per pixel at 1',default='1',short='s'"`
	TSPL   bool   `kong:"help='write the TSPL byte stream instead of a PNG'"`
}

func (c *renderCmd) Run(opt *Options) error {
	setupLogger(opt)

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

	ctx := context.Background()

	label, err := db.GetLabel(ctx, c.Label)
	if err != nil {
		return fmt.Errorf("label %q: %w", c.Label, err)
	}

	result, err := raster.Render(label, fonts)
	if err != nil {
		return err
	}

	out, err := os.Create(c.Output)
	if err != nil {
		return fmt.Errorf("create %q: %w", c.Output, err)
	}
	defer out.Close()

	if c.TSPL {
		media, err := db.GetMedia(ctx, label.MediaID)
		if err != nil {
			return fmt.Errorf("media %q: %w", label.MediaID, err)
		}

		printers, err := db.ListPrinters(ctx)
		if err != nil {
			return err
		}
		if len(printers) == 0 {
			return fmt.Errorf("no printer configured")
		}

		if err := tspl.WriteJob(out, tspl.Job{
			Bitmap: result.Bitmap, Media: media, Printer: printers[0],
			Sets: 1, Copies: 1,
		}); err != nil {
			return err
		}
	} else if err := result.Bitmap.PNG(out, c.Scale); err != nil {
		return err
	}

	fmt.Printf("wrote %s (%dx%d dots)\n", c.Output, result.Bitmap.Width, result.Bitmap.Height)
	return out.Close()
}
