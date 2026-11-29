require "json"
require "net/http"

class CdnService
  class SecretsMissing < StandardError; end
  class PurgeFailed < StandardError; end
  class PurgeRefused < StandardError; end

  def self.purge_later(files: [], prefixes: [])
    batch = ActiveSupport::IsolatedExecutionState[:catalog_cdn_batch]
    if batch && prefixes.empty?
      batch.concat(files)
    elsif Rails.application.config.x.cdn_purge
      CdnPurgeJob.perform_later(files: files, prefixes: prefixes)
    end
  end

  def self.collect_files
    previous = ActiveSupport::IsolatedExecutionState[:catalog_cdn_batch]
    files = ActiveSupport::IsolatedExecutionState[:catalog_cdn_batch] = []
    yield
    files.uniq
  ensure
    ActiveSupport::IsolatedExecutionState[:catalog_cdn_batch] = previous
  end

  def self.secrets
    zone_id, token = ENV.values_at("CLOUDFLARE_ZONE_ID", "CLOUDFLARE_PURGE_TOKEN")
    raise SecretsMissing, "CLOUDFLARE_ZONE_ID and CLOUDFLARE_PURGE_TOKEN are required" if zone_id.blank? || token.blank?

    [ zone_id, token ]
  end

  def self.purge(files: [], prefixes: [])
    zone_id, token = secrets
    bodies = []
    bodies << { files: files } if files.any?
    bodies << { prefixes: prefixes } if prefixes.any?
    post(path: "/client/v4/zones/#{zone_id}/purge_cache", token: token, bodies: bodies)
  end

  def self.post(path:, token:, bodies:)
    headers = { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" }
    Net::HTTP.start("api.cloudflare.com", 443, use_ssl: true, open_timeout: 10, read_timeout: 30, write_timeout: 30) do |http|
      bodies.each { |body| accept!(http.post(path, body.to_json, headers)) }
    end
  rescue PurgeFailed, PurgeRefused
    raise
  rescue StandardError => error
    raise PurgeFailed, error.class.name
  end
  private_class_method :post

  def self.accept!(answer)
    return if answer.code == "200" && JSON.parse(answer.body)["success"] == true
    raise PurgeFailed, "Cloudflare answered #{answer.code}" if answer.code == "429" || answer.code.start_with?("5")

    raise PurgeRefused, "Cloudflare answered #{answer.code}"
  end
  private_class_method :accept!
end
