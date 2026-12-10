defmodule MySciNetWeb.PageControllerTest do
  use MySciNetWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    # renders (with a flash) even when the cluster stats can't be loaded
    assert html_response(conn, 200) =~ "my.SciNet"
  end
end
