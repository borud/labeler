// Package labelerd is the command line interface to the label designer server.
package labelerd

// Options is the top level command line interface.
type Options struct {
	Serve   serveCmd   `kong:"cmd,default='1',help='run the label designer server'"`
	Render  renderCmd  `kong:"cmd,help='render a stored label to a PNG file'"`
	Version versionCmd `kong:"cmd,help='print build information'"`

	Database  string `kong:"help='database file, or :memory: for an ephemeral one',default='labels.db',short='d'"`
	FontDir   string `kong:"help='directory of additional TrueType or OpenType fonts'"`
	LogLevel  string `kong:"help='log level: debug, info, warn or error',default='info',enum='debug,info,warn,error'"`
	LogFormat string `kong:"help='log format: text or json',default='text',enum='text,json'"`
}
