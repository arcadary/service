class MediaOrderingService
  def self.arrange(records:)
    offset = records.map(&:position).max.to_i + 1
    moved = records.each_with_index.reject { |record, index| record.position == index }
    moved.each { |record, index| record.update!(position: offset + index) }
    moved.each { |record, index| record.update!(position: index) }
  end

  def self.place(records:, record:, position:, error:)
    others = records - [ record ]
    raise error unless position.between?(0, others.size)

    arrange(records: others.insert(position, record))
  end
end
