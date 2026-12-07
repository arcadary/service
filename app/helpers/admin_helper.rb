module AdminHelper
  def admin_video_types
    [ [ "Full playthrough", "false" ], [ "Gameplay sample", "true" ] ]
  end

  DEVICE_MARKS = {
    "works" => "✓", "attention" => "!", "does_not_work" => "/",
    "unknown" => "?", "mixed" => "±"
  }.freeze

  def admin_verification_options
    GameBrowserService::DEVICES.map do |device, label|
      [ label, Release::STATUS_LABELS.map { |status, text| [ text, "#{device}:#{status}" ] } ]
    end
  end

  def admin_sort_heading(label:, column:)
    tag.th(scope: "col", aria: { sort: admin_sort_state(column) }) do
      admin_sort_link(label: label, column: column)
    end
  end

  def admin_sort_state(*columns)
    return "none" unless columns.include?(@filters[:sort])

    @filters[:direction] == "asc" ? "ascending" : "descending"
  end

  def admin_sort_link(label:, column:, icon: nil)
    state = admin_sort_state(column)
    direction = state == "ascending" ? "desc" : "asc"
    arrow = { "ascending" => "↑", "descending" => "↓", "none" => "↕" }.fetch(state)
    label_content = icon ? image_tag(icon, alt: label, class: "size-4") : label

    link_to admin_games_path(@filters.merge(sort: column, direction: direction).compact_blank),
      title: ("Sort by #{label}" if icon), class: "inline-flex items-center gap-1 hover:text-ink" do
      safe_join([ label_content, tag.span(arrow, aria: { hidden: true }) ])
    end
  end

  def admin_device_status(device:, status:)
    label = "#{GameBrowserService::DEVICES.fetch(device)}: #{Release::STATUS_LABELS.fetch(status, 'Mixed')}"
    mark_styles = case status
    when "works" then "border-green-500 bg-green-500 text-zinc-950"
    when "attention" then "border-amber-400 bg-amber-400 text-zinc-950"
    when "does_not_work" then "border-zinc-500 text-zinc-600 dark:border-strong dark:text-muted"
    when "unknown" then "border-dashed text-muted"
    end

    tag.span(class: "inline-flex items-center gap-1", title: label) do
      safe_join([
        image_tag("admin/#{device}.svg", alt: "", class: "size-4"),
        tag.span(DEVICE_MARKS.fetch(status), class: class_names("inline-grid size-5 place-items-center rounded-full border text-xs font-medium", mark_styles),
          aria: { hidden: true }),
        tag.span(label, class: "sr-only")
      ])
    end
  end

  def admin_media_count(type:, count:)
    label = pluralize(count, type)
    tag.span(class: "inline-flex items-center gap-1", title: label) do
      safe_join([
        image_tag("admin/#{type}.svg", alt: "", class: "size-4"),
        tag.span(count, aria: { hidden: true }),
        tag.span(label, class: "sr-only")
      ])
    end
  end

  def draft_fact(field)
    @draft.fetch(:facts, {}).fetch(field, @game.public_send(field))
  end

  def draft_titles
    rows = @draft.fetch(:titles) { @game.titles.map { |language, title| { language: language, title: title } } }
    rows.reject { |row| row[:title].blank? } + [ {} ]
  end

  def editor_diff_value(value)
    case value
    when nil then "—"
    when Hash then value.map { |key, text| "#{key}: #{text}" }.join("\n").presence || "—"
    when Array then VideoChaptersService.editor_text(chapters: value)
    else value.to_s
    end
  end
end
