defmodule MySciNetWeb.StorageHTML do
  use MySciNetWeb, :html
  embed_templates "storage_html/*"

  @doc "Convert bytes to a human-readable string."
  def human_bytes(b) when is_integer(b) and b > 0 do
    # Gettext macro expects message keys to expand to strings at compile-time
    cond do
      b >= 1024 * 1024 * 1024 * 1024 ->
        threshold = 1024 * 1024 * 1024 * 1024
        gettext("%{val} TiB", val: Float.round(b / threshold, 2))

      b >= 1024 * 1024 * 1024 ->
        threshold = 1024 * 1024 * 1024
        gettext("%{val} GiB", val: Float.round(b / threshold, 2))

      b >= 1024 * 1024 ->
        threshold = 1024 * 1024
        gettext("%{val} MiB", val: Float.round(b / threshold, 2))

      b >= 1024 ->
        threshold = 1024
        gettext("%{val} KiB", val: Float.round(b / threshold, 2))

      true ->
        gettext("%{val} B", val: b)
    end
  end

  def human_bytes(0), do: gettext("0 B")

  @doc "Format inode counts with K/M/G suffixes for readability."
  def human_inodes(n) when is_integer(n) and n > 0 do
    units = [{1_000_000_000, "G"}, {1_000_000, "M"}, {1_000, "K"}]

    case Enum.find(units, fn {threshold, _} -> n >= threshold end) do
      {threshold, unit} -> "#{Float.round(n / threshold, 2)}#{unit}"
      nil -> "#{n}"
    end
  end

  def human_inodes(0), do: "0"

  @doc "Return a tailwind/daisyUI background class for a filled bar based on percent."
  def fill_class(percent) when is_number(percent) do
    cond do
      percent >= 90 -> "bg-error"
      percent >= 70 -> "bg-warning"
      true -> "bg-primary"
    end
  end

  @doc "Return the matching content text class for a filled bar (theme-safe)."
  def fill_text_class(percent) when is_number(percent) do
    cond do
      percent >= 90 -> "text-error-content"
      percent >= 70 -> "text-warning-content"
      true -> "text-primary-content"
    end
  end

  @doc "Percent of max used; 0 when there is no quota or a value is invalid (nil)."
  def usage_percent(used, max) when is_integer(used) and is_integer(max) and max > 0,
    do: round(100.0 * used / max)

  def usage_percent(_used, _max), do: 0

  @doc "Format a value according to type (:bytes or :inodes)."
  def format_val(v, :bytes), do: human_bytes(v)
  def format_val(v, :inodes), do: human_inodes(v)
  def format_val(v, _), do: to_string(v)

  @doc "Function component rendering a usage bar + label.
  Accepts assigns: :percent, :used, :max, :format (:bytes|:inodes)"
  def usagebar(assigns) do
    assigns =
      assigns
      |> Phoenix.Component.assign_new(:percent, fn -> 0 end)
      |> Phoenix.Component.assign_new(:used, fn -> 0 end)
      |> Phoenix.Component.assign_new(:max, fn -> 0 end)
      |> Phoenix.Component.assign_new(:format, fn -> :bytes end)

    ~H"""
    <div>
      <div aria-hidden="true" class="w-full bg-base-200 rounded h-6 overflow-hidden relative">
        <div
          class={"absolute left-0 top-0 h-6 flex items-center justify-center text-sm font-semibold " <> fill_text_class(@percent) <> " " <> fill_class(@percent)}
          style={"width: #{min(@percent, 100)}%;"}
        >
          <%= if @percent >= 15 do %>
            <span class="px-1">{@percent}%</span>
          <% end %>
        </div>
      </div>

      <%!-- nil means the source data was invalid, distinct from 0 --%>
      <div class="text-xs text-base-content/50 mb-1">
        <%= cond do %>
          <% is_nil(@used) -> %>
            <span class="text-warning">{gettext("Invalid usage data")}</span>
          <% is_nil(@max) -> %>
            {gettext("Used %{used}", used: format_val(@used, @format))}
            <span class="text-warning">{gettext("(invalid quota)")}</span>
          <% @max > 0 -> %>
            {gettext("Used %{used} out of %{max}",
              used: format_val(@used, @format),
              max: format_val(@max, @format)
            )}
          <% true -> %>
            {gettext("Used %{used} (no quota)", used: format_val(@used, @format))}
        <% end %>
      </div>
    </div>
    """
  end

  def display_path(<<"/trillium_", rest::binary>>), do: "/" <> rest
  def display_path(path) when is_binary(path), do: path
end
