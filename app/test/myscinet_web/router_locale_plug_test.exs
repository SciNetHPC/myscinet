defmodule MySciNetWeb.RouterLocalePlugTest do
  use ExUnit.Case, async: true

  import Plug.Test
  import Plug.Conn

  alias MySciNetWeb.Plugs.SetLocale

  # what the :browser pipeline has done before SetLocale runs
  defp call_browser_pipeline(conn, session \\ %{}) do
    conn
    |> init_test_session(session)
    |> fetch_query_params()
    |> SetLocale.call(SetLocale.init([]))
  end

  test "sets locale to en when Accept-Language is en" do
    _conn = conn(:get, "/") |> put_req_header("accept-language", "en") |> call_browser_pipeline()
    assert Gettext.get_locale(MySciNetWeb.Gettext) == "en"
  end

  test "sets locale to fr when Accept-Language is fr" do
    _conn = conn(:get, "/") |> put_req_header("accept-language", "fr") |> call_browser_pipeline()
    assert Gettext.get_locale(MySciNetWeb.Gettext) == "fr"
  end

  test "sets locale to fr when Accept-Language is fr-CA" do
    _conn =
      conn(:get, "/") |> put_req_header("accept-language", "fr-CA") |> call_browser_pipeline()

    assert Gettext.get_locale(MySciNetWeb.Gettext) == "fr"
  end

  test "sets locale to fr when Accept-Language is fr-CA,fr;q=0.9,en;q=0.8" do
    _conn =
      conn(:get, "/")
      |> put_req_header("accept-language", "fr-CA,fr;q=0.9,en;q=0.8")
      |> call_browser_pipeline()

    assert Gettext.get_locale(MySciNetWeb.Gettext) == "fr"
  end

  test "defaults to en when Accept-Language is not set" do
    _conn = conn(:get, "/") |> call_browser_pipeline()
    assert Gettext.get_locale(MySciNetWeb.Gettext) == "en"
  end

  test "defaults to en when Accept-Language is not supported" do
    _conn = conn(:get, "/") |> put_req_header("accept-language", "es") |> call_browser_pipeline()
    assert Gettext.get_locale(MySciNetWeb.Gettext) == "en"
  end

  test "?locale= takes precedence over session and Accept-Language" do
    conn =
      conn(:get, "/?locale=fr")
      |> put_req_header("accept-language", "en")
      |> call_browser_pipeline(%{locale: "en"})

    assert Gettext.get_locale(MySciNetWeb.Gettext) == "fr"
    assert get_session(conn, :locale) == "fr"
  end

  test "session locale takes precedence over Accept-Language" do
    _conn =
      conn(:get, "/")
      |> put_req_header("accept-language", "en")
      |> call_browser_pipeline(%{locale: "fr"})

    assert Gettext.get_locale(MySciNetWeb.Gettext) == "fr"
  end
end
