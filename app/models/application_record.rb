class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  def self.matching(query, *columns)
    term = "%#{sanitize_sql_like(query)}%"
    where(columns.map { |column| arel_table[column].matches(term, "\\") }.inject(:or))
  end
end
