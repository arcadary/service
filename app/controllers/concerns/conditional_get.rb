module ConditionalGet
  extend ActiveSupport::Concern

  private
    def answer_not_modified(records:, version:, max_age: 5.minutes)
      expires_in max_age, public: true
      fresh_when(etag: [ version, *records ], last_modified: records.map(&:updated_at).max, public: true)
    end
end
