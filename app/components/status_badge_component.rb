class StatusBadgeComponent < ViewComponent::Base
  APPEARANCES = {
    "works" => [ "✓ Works", nil ],
    "attention" => [ "！Needs attention", "outline" ],
    "does_not_work" => [ "⊘ Does not work", "danger" ],
    "unknown" => [ "？Unknown", "dashed" ],
    "mixed" => [ "Mixed", "outline" ],
    "verified" => [ "Known good copy", nil ],
    "unverified" => [ "Unverified", "dashed" ],
    "waiting" => [ "Waiting", "outline" ],
    "attached" => [ "Attached", "secondary" ],
    "rejected" => [ "Rejected", "danger" ],
    "expired" => [ "Expired", "dashed" ]
  }.freeze

  def initialize(status:)
    @label, @variant = APPEARANCES.fetch(status)
  end

  def call
    render(BadgeComponent.new(variant: @variant)) { @label }
  end
end
