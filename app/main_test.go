package main

import (
    "net/http/httptest"
    "testing"
)

func TestRoutes(t *testing.T) {
    for _, c := range []struct {
        path string
        ready bool
        want int
    }{
        {"/",true,200}, {"/readyz",true,200}, {"/readyz",false,503},
        {"/healthz",false,200}, {"/missing",true,404},
    } {
        w := httptest.NewRecorder()
        routes(c.ready).ServeHTTP(w, httptest.NewRequest("GET",c.path,nil))
        if w.Code != c.want { t.Errorf("%s: got %d, want %d",c.path,w.Code,c.want) }
    }
}
