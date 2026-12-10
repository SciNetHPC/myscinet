defmodule MySciNetWeb.StorageController do
  use MySciNetWeb, :controller

  @valid_allocation_name ~r/\A[a-zA-Z0-9_-]+\z/

  def index(conn, _params) do
    user_storage(conn, %{"id" => conn.assigns.current_user.username})
  end

  def user_storage(conn, %{"id" => username}) do
    # gather allocations for user and filter allowed prefixes
    allocations =
      case MySciNetWeb.AllocationController.get_allocations_for_user(username) do
        {:ok, allocs} ->
          allocs
          |> Enum.flat_map(fn {_, a} -> a end)
          |> Enum.uniq()

        error ->
          dbg(error)
          []
      end

    {:ok, %{groups: groups}} = MySciNet.LDAP.user_info(username)

    # Slurm accounts only exist once a user has used a cluster, so PIs who
    # never log in have none; their LDAP (unix) groups are what grant access
    # to /project and /archive. Groups without storage simply yield no row.
    memberships = Enum.uniq(allocations ++ groups)

    with {:ok, personal} <-
           du_storage(["du:trillium_home:#{username}", "du:trillium_scratch:#{username}"]),
         {:ok, projects} <- project_storage(memberships),
         {:ok, specials} <- du_storage(special_keys(username, groups)) do
      # archive is secondary: if it fails, its rows are just left out
      storage = personal ++ projects ++ specials ++ archive_storage(memberships)
      render(conn, :index, storage: storage)
    else
      error ->
        dbg(error)

        conn
        |> put_flash(:error, "Failed to retrieve storage information.")
        |> render(:index)
    end
  end

  # per-member breakdown of one HPSS archive group, rendered with the same
  # page as the /project breakdown
  def archive(conn, %{"id" => name}) do
    with_archive(conn, name, fn _members ->
      render(conn, :breakdown,
        path: "/archive/#{name}",
        csv_url: ~p"/storage/archive/#{name}/users.csv",
        show_progress: false
      )
    end)
  end

  # same columns as project_users_csv
  def archive_users_csv(conn, %{"id" => name}) do
    with_archive(conn, name, fn members ->
      # usernames come only from the hpss data: a missing one is left blank
      # (the page then shows the uid) so publisher problems stay visible
      rows =
        for {uid, m} <- members, map_size(m) > 0 do
          "#{uid},#{m[:user]},#{parse_int(m[:files_used])},#{parse_int(m[:bytes_used])}\n"
        end

      conn
      |> put_resp_content_type("text/csv")
      |> send_resp(:ok, ["uid,username,num_inodes,sum_size\n" | rows])
    end)
  end

  # same access as /project: superusers, and users whose allocations include
  # the archive group's name (having files in the group is not enough)
  defp with_archive(conn, name, fun) do
    with_allocation(conn, name, fn ->
      with {:ok, gids} <- archive_gids_by_name(),
           {:gid, gid} when is_binary(gid) <- {:gid, gids[name]},
           {:ok, [uids]} when is_list(uids) <-
             MySciNet.Redis.pipeline([["SMEMBERS", "hpss:gid:#{gid}:uids"]]),
           {:ok, members} <-
             MySciNet.Redis.hgetalls(
               Enum.map(uids, &"hpss:user-group:#{gid}:#{&1}"),
               fn _k, v -> v end
             ) do
        fun.(Enum.zip(uids, members))
      else
        {:gid, nil} ->
          not_found(conn)

        error ->
          dbg(error)
          conn |> put_status(:internal_server_error) |> text("error reading archive data")
      end
    end)
  end

  # archive group name => accounting gid. There's no name index in redis,
  # so read every group's name (one round trip; names are unique).
  defp archive_gids_by_name do
    with {:ok, [gids]} when is_list(gids) <-
           MySciNet.Redis.pipeline([["SMEMBERS", "hpss:idx:groups"]]),
         {:ok, names} <- hget_archive_names(gids) do
      # a per-command error reply comes back as a %Redix.Error{} in the list
      {:ok,
       for({name, gid} <- Enum.zip(names, gids), is_binary(name), into: %{}, do: {name, gid})}
    else
      {:error, _} = error -> error
      other -> {:error, other}
    end
  end

  defp hget_archive_names([]), do: {:ok, []}

  defp hget_archive_names(gids) do
    MySciNet.Redis.pipeline(for g <- gids, do: ["HGET", "hpss:group:#{g}", "archive"])
  end

  defp not_found(conn) do
    conn |> put_status(:not_found) |> text("not found or not permitted")
  end

  def project(conn, %{"id" => project_id}) do
    with_allocation(conn, project_id, fn ->
      render(conn, :breakdown,
        path: "/project/#{project_id}",
        csv_url: ~p"/storage/project/#{project_id}/users.csv",
        show_progress: true
      )
    end)
  end

  def project_users_csv(conn, %{"id" => project_id}) do
    with_allocation(conn, project_id, fn ->
      case System.cmd("/venv/bin/vast_usage_by_user.py", ["/trillium_project/#{project_id}"]) do
        {output, 0} ->
          conn
          |> put_resp_content_type("text/csv")
          |> put_resp_header("cache-control", "max-age=3600, private")
          |> send_resp(:ok, enrich_csv_with_usernames(output))

        {_output, _code} ->
          conn
          |> put_status(:internal_server_error)
          |> text("error collecting project usage")
      end
    end)
  end

  defp with_allocation(conn, name, fun) do
    cond do
      not (name =~ @valid_allocation_name) ->
        conn |> put_status(:bad_request) |> text("invalid allocation name")

      not authorized_for_allocation?(conn, name) ->
        not_found(conn)

      true ->
        fun.()
    end
  end

  defp authorized_for_allocation?(conn, name) do
    MySciNetWeb.Permissions.is_superuser?(conn) or
      case MySciNetWeb.AllocationController.get_allocations_for_user(
             conn.assigns.current_user.username
           ) do
        {:ok, allocs} ->
          allocs
          |> Enum.flat_map(fn {_, a} -> a end)
          |> Enum.member?(name)

        _ ->
          false
      end
  end

  defp enrich_csv_with_usernames(csv_text) do
    [header | rows] = String.split(String.trim(csv_text), "\n")
    uid_numbers = Enum.map(rows, fn row -> row |> String.split(",", parts: 2) |> hd() end)

    username_map =
      case MySciNet.LDAP.users_by_uid_numbers(uid_numbers) do
        {:ok, map} -> map
        _ -> %{}
      end

    [_, rest_header] = String.split(header, ",", parts: 2)

    new_rows =
      Enum.map(rows, fn row ->
        [uid, rest] = String.split(row, ",", parts: 2)
        "#{uid},#{Map.get(username_map, uid, "")},#{rest}"
      end)

    Enum.join(["uid,username," <> rest_header | new_rows], "\n") <> "\n"
  end

  # HPSS tape (/archive) usage, one row per accounting group whose name is
  # one of the user's memberships (as for /project rows), in the same shape
  # and order as project_storage.
  defp archive_storage([]), do: []

  defp archive_storage(memberships) do
    with {:ok, gids} <- archive_gids_by_name(),
         keys = for(name <- memberships, gid = gids[name], do: "hpss:group:#{gid}"),
         {:ok, groups} <- MySciNet.Redis.hgetalls(keys, fn _k, v -> v end) do
      groups
      |> Enum.reject(&(map_size(&1) == 0))
      |> Enum.map(&archive_row/1)
      |> Enum.sort_by(& &1.archive, :desc)
    else
      error ->
        dbg(error)
        []
    end
  end

  defp archive_row(group) do
    # quota_tb/inode_quota absent means unallocated (never 0); TB is decimal.
    # Unparsable values become nil, which the page shows as invalid.
    quota_bytes =
      case group[:quota_tb] do
        nil -> 0
        tb -> if n = parse_num(tb), do: round(n * 1.0e12)
      end

    inode_quota = if q = group[:inode_quota], do: parse_int(q), else: 0

    %{
      archive: group[:archive],
      path: "/archive/#{group[:archive]}",
      state: Map.get(group, :inode_status, "OK"),
      used_capacity: parse_int(group[:bytes_used]),
      soft_limit: quota_bytes,
      used_inodes: parse_int(group[:files_used]),
      soft_limit_inodes: inode_quota
    }
  end

  # the hpss data comes from another system: anything that isn't a number
  # becomes nil (shown as invalid) rather than failing the whole page
  defp parse_int(s), do: if(n = parse_num(s), do: round(n))

  defp parse_num(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} ->
        n

      _ ->
        case Float.parse(s) do
          {f, ""} -> f
          _ -> nil
        end
    end
  end

  defp parse_num(_), do: nil

  # Trillium (VAST) usage rows from the du:* hashes, in the same shape as
  # archive_row. Missing keys are skipped.
  defp du_storage(keys) do
    with {:ok, hashes} <- MySciNet.Redis.hgetalls(keys, fn _k, v -> v end) do
      {:ok, for(h <- hashes, map_size(h) > 0, do: du_row(h))}
    end
  end

  # /project rows, one per group, sorted by name descending (rrg- before def-)
  defp project_storage(memberships) do
    names = Enum.sort(memberships, :desc)

    with {:ok, hashes} <-
           MySciNet.Redis.hgetalls(
             Enum.map(names, &"du:trillium_project:#{&1}"),
             fn _k, v -> v end
           ) do
      {:ok,
       for {name, h} <- Enum.zip(names, hashes), map_size(h) > 0 do
         Map.put(du_row(h), :project, name)
       end}
    end
  end

  defp du_row(h) do
    %{
      path: h[:path],
      state: h[:state],
      used_capacity: parse_int(h[:used_capacity]),
      soft_limit: parse_int(h[:soft_limit]),
      used_inodes: parse_int(h[:used_inodes]),
      soft_limit_inodes: parse_int(h[:soft_limit_inodes])
    }
  end

  # commercial users have special directories (no breakdown page: they are
  # LDAP groups, not allocations)
  defp special_keys(username, groups) do
    ["du:trillium_home:#{String.first(username)}:#{username}"] ++
      for(group <- groups, do: "du:trillium_scratch:#{String.first(group)}:#{group}") ++
      for group <- groups, do: "du:trillium_project:#{String.first(group)}:#{group}"
  end
end
