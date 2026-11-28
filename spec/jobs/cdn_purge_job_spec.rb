require "rails_helper"
require_relative "../support/log_helpers"

RSpec.describe CdnPurgeJob do
  include ActiveJob::TestHelper
  include LogHelpers

  let(:prefixes) { [ "media.example/videos/7c1f0a52-0d39-4c43-a3a4-6d3b1f0e9a11/" ] }

  it "gives up after its retries with an error in the log that names no URL" do
    allow(CdnService).to receive(:purge).and_raise(CdnService::PurgeFailed, "Cloudflare answered 503")
    described_class.perform_later(prefixes: prefixes)
    log = captured_log do
      11.times { perform_enqueued_jobs }
      expect { perform_enqueued_jobs }.to raise_error(CdnService::PurgeFailed)
    end
    expect(CdnService).to have_received(:purge).with(files: [], prefixes: prefixes).exactly(12).times
    expect(log).to include("Stopped retrying CdnPurgeJob", "Cloudflare answered 503")
    expect(log).not_to include("media.example", "7c1f0a52")
  end

  it "fails at once when Cloudflare refuses the purge" do
    allow(CdnService).to receive(:purge).and_raise(CdnService::PurgeRefused, "Cloudflare answered 403")
    described_class.perform_later(prefixes: prefixes)
    expect { perform_enqueued_jobs }.to raise_error(CdnService::PurgeRefused)
    expect(enqueued_jobs).to be_empty
  end
end
