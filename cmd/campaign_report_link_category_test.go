package main

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/knadh/listmonk/internal/i18n"
	"github.com/labstack/echo/v4"
)

func TestCampaignReportLinkCategoryFilter(t *testing.T) {
	langB, err := os.ReadFile(filepath.Join("..", "i18n", "en.json"))
	if err != nil {
		t.Fatalf("reading i18n/en.json: %v", err)
	}
	translator, err := i18n.New(langB)
	if err != nil {
		t.Fatalf("initializing i18n: %v", err)
	}
	a := &App{i18n: translator}
	e := echo.New()
	ctx := func(query string) echo.Context {
		req := httptest.NewRequest(http.MethodGet, "/?"+query, nil)
		return e.NewContext(req, httptest.NewRecorder())
	}

	for _, valid := range []string{"", "link", "attachment", "unsubscribe"} {
		got, err := a.campaignReportLinkCategory(ctx("link_category=" + valid))
		if err != nil || got != valid {
			t.Fatalf("link_category=%q => %q, %v", valid, got, err)
		}
	}

	_, err = a.campaignReportLinkCategory(ctx("link_category=optin"))
	var httpErr *echo.HTTPError
	if err == nil || !errors.As(err, &httpErr) || httpErr.Code != http.StatusBadRequest {
		t.Fatalf("invalid category = %v, want 400", err)
	}
}
