class PageService
  PER_PAGE = 25

  Page = Data.define(:records, :total, :number) do
    def previous
      number - 1 if number > 1
    end

    def next
      number + 1 if number * PER_PAGE < total
    end

    def first
      (number - 1) * PER_PAGE + 1
    end

    def last
      [ number * PER_PAGE, total ].min
    end
  end

  def self.paginate(relation:, page:)
    total = relation.count
    number = page.clamp(1, [ total.fdiv(PER_PAGE).ceil, 1 ].max)
    Page.new(records: relation.offset((number - 1) * PER_PAGE).limit(PER_PAGE).to_a, total: total, number: number)
  end
end
