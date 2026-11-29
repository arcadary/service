module AdminHelper
  def admin_verification_options
    GameBrowserService::DEVICES.map do |device, label|
      [ label, GameBrowserService::STATUS_LABELS.map { |status, text| [ text, "#{device}:#{status}" ] } ]
    end
  end

  def admin_sort_heading(label:, column:)
    current = @filters[:sort] == column
    ascending = @filters[:direction] == "asc"
    aria_sort = current ? (ascending ? "ascending" : "descending") : "none"
    direction = current && ascending ? "desc" : "asc"
    icon = current ? (ascending ? "↑" : "↓") : "↕"

    tag.th(scope: "col", aria: { sort: aria_sort }) do
      link_to admin_games_path(@filters.merge(sort: column, direction: direction).compact_blank), class: "inline-flex gap-1 hover:text-ink" do
        safe_join([ label, tag.span(icon, aria: { hidden: true }) ])
      end
    end
  end

  def draft_fact(field)
    @draft.fetch(:facts, {}).fetch(field, @game.public_send(field))
  end

  def editor_diff_value(value)
    case value
    when nil then "—"
    when Array then VideoChaptersService.editor_text(chapters: value)
    else value.to_s
    end
  end
end
