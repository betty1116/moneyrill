// Package apierr is an error a client may read: a message and an HTTP status, like an Error with a statusCode in the
// Node server. Anything else that reaches the HTTP layer is an internal error and is answered as "Request failed".
package apierr

type Error struct {
	Status int
	Msg    string
}

func (e *Error) Error() string { return e.Msg }

// Bad is a 400, the default for an Error thrown by a Node service.
func Bad(msg string) error { return &Error{400, msg} }

// New is an error with its own status (404, 409 ...).
func New(status int, msg string) error { return &Error{status, msg} }
