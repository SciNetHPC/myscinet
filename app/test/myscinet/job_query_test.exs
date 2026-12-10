defmodule MySciNet.JobQueryTest do
  use ExUnit.Case, async: true

  alias MySciNet.JobQuery

  describe ".parse/1" do
    test "parses empty string as []" do
      assert JobQuery.parse(" ") == {:ok, []}
    end

    test "parses 'cluster:trillium nodes:4'" do
      assert JobQuery.parse("cluster:trillium nodes:4") ==
               {:ok, [{:is_eq, :cluster, {:ident, :trillium}}, {:is_eq, :nodes, {:number, 4}}]}
    end

    test "parses 'cluster:trillium'" do
      assert JobQuery.parse("cluster:trillium") ==
               {:ok, [{:is_eq, :cluster, {:ident, :trillium}}]}
    end

    test "parses 'nodes:4'" do
      assert JobQuery.parse("nodes:4") == {:ok, [{:is_eq, :nodes, {:number, 4}}]}
    end

    test "parses 'nodes<4'" do
      assert JobQuery.parse("nodes<4") == {:ok, [{:is_lt, :nodes, {:number, 4}}]}
    end

    test "parses 'nodes<=4'" do
      assert JobQuery.parse("nodes<=4") == {:ok, [{:is_le, :nodes, {:number, 4}}]}
    end

    test "parses 'nodes>4'" do
      assert JobQuery.parse("nodes>4") == {:ok, [{:is_gt, :nodes, {:number, 4}}]}
    end

    test "parses 'nodes>=4'" do
      assert JobQuery.parse("nodes>=4") == {:ok, [{:is_ge, :nodes, {:number, 4}}]}
    end
  end
end
