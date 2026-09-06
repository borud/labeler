package labelerd

import (
	"fmt"

	"github.com/borud/labeler/pkg/appinfo"
)

type versionCmd struct{}

func (c *versionCmd) Run(_ *Options) error {
	fmt.Println(appinfo.String())
	return nil
}
