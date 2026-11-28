require "rails_helper"

RSpec.describe CdnService do
  include ActiveJob::TestHelper

  let(:http) { instance_double(Net::HTTP) }
  let(:files) { Array.new(250) { |index| "https://media.example/screenshots/#{index}.png" } }
  let(:prefix) { "media.example/videos/7c1f0a52-0d39-4c43-a3a4-6d3b1f0e9a11/" }

  def cloudflare_answer(code: "200", body: { success: true, errors: [], messages: [], result: { id: "test-zone" } }.to_json)
    instance_double(Net::HTTPResponse, code: code, body: body)
  end

  before do
    stub_const("ENV", ENV.to_h.merge("CLOUDFLARE_ZONE_ID" => "test-zone", "CLOUDFLARE_PURGE_TOKEN" => "test-token"))
    allow(Net::HTTP).to receive(:start) { |*, **, &block| block.call(http) }
    allow(http).to receive(:post).and_return(cloudflare_answer)
  end

  it "queues a purge only where purging is on, as in production" do
    expect { described_class.purge_later(files: files.first(1)) }.not_to have_enqueued_job(CdnPurgeJob)
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    expect { described_class.purge_later(prefixes: [ prefix ]) }.to have_enqueued_job(CdnPurgeJob).with(files: [], prefixes: [ prefix ])
  end

  it "requires the zone and the token, so production does not boot without them" do
    ENV["CLOUDFLARE_PURGE_TOKEN"] = ""
    expect { described_class.secrets }.to raise_error(CdnService::SecretsMissing)
  end

  it "purges files in batches of at most 100 and prefixes in one request over one connection with the token" do
    requests = []
    allow(http).to receive(:post) do |*request|
      requests << request
      cloudflare_answer
    end
    described_class.purge(files: files, prefixes: [ prefix ])
    expect(Net::HTTP).to have_received(:start).with("api.cloudflare.com", 443, hash_including(use_ssl: true)).once
    headers = { "Authorization" => "Bearer test-token", "Content-Type" => "application/json" }
    bodies = [ { files: files.first(100) }, { files: files[100, 100] }, { files: files.last(50) }, { prefixes: [ prefix ] } ]
    expect(requests).to eq(bodies.map { |body| [ "/client/v4/zones/test-zone/purge_cache", body.to_json, headers ] })
  end

  it "fails a throttled, unavailable or unreachable Cloudflare for a retry and refuses any other answer at once" do
    { "429" => "{}", "502" => "<html>Bad gateway</html>" }.each do |code, body|
      allow(http).to receive(:post).and_return(cloudflare_answer(code: code, body: body))
      expect { described_class.purge(prefixes: [ prefix ]) }.to raise_error(CdnService::PurgeFailed, "Cloudflare answered #{code}")
    end
    allow(Net::HTTP).to receive(:start).and_raise(Net::OpenTimeout)
    expect { described_class.purge(prefixes: [ prefix ]) }.to raise_error(CdnService::PurgeFailed, "Net::OpenTimeout")
    allow(Net::HTTP).to receive(:start) { |*, **, &block| block.call(http) }
    allow(http).to receive(:post).and_return(cloudflare_answer(code: "403", body: { success: false, errors: [ { code: 10000, message: "Authentication error" } ] }.to_json))
    expect { described_class.purge(files: files) }.to raise_error(CdnService::PurgeRefused, "Cloudflare answered 403")
    expect(http).to have_received(:post).exactly(3).times
  end
end
