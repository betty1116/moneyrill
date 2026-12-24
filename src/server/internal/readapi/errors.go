package readapi

// BadRequest is an error whose message the caller may see (a 400).
// Database errors are not BadRequest: they are logged and answered as "Request failed".
type BadRequest string

func (e BadRequest) Error() string { return string(e) }
