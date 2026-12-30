package main

import (
    "context"
    "io"
    "log"
    "net/http"
    "os"
    "os/signal"
    "syscall"
    "time"
)

func routes(ready bool) http.Handler {
    mux := http.NewServeMux()
    mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
        io.WriteString(w, "ok")
    })
    mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
        if !ready {
            http.Error(w, "not ready", http.StatusServiceUnavailable)
            return
        }
        io.WriteString(w, "ready")
    })
    mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
        w.Header().Set("Content-Type", "application/json")
        io.WriteString(w, `{"service":"stockroom","status":"ok"}`)
    })
    return mux
}

func main() {
    ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
    defer stop()
    server := &http.Server{
        Addr: ":8080", Handler: routes(os.Getenv("FAIL_READINESS") != "true"),
        ReadHeaderTimeout: 3*time.Second, WriteTimeout: 5*time.Second, IdleTimeout: 30*time.Second,
    }
    go func() {
        if err := server.ListenAndServe(); err != nil && err != http.ErrServerClosed {
            log.Fatal(err)
        }
    }()
    <-ctx.Done()
    deadline, cancel := context.WithTimeout(context.Background(), 10*time.Second)
    defer cancel()
    if err := server.Shutdown(deadline); err != nil { log.Print(err) }
}
