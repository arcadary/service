require "rails_helper"

RSpec.describe GameCachePurgeService do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:started_at) { Time.zone.local(2026, 11, 30, 12) }
  let(:requests) { [] }

  before do
    travel_to started_at
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    allow(described_class).to receive(:sleep) { |delay| travel delay.seconds }
    allow(CdnService).to receive(:purge) do |tags:|
      requests << [ Time.current, tags ]
    end
  end

  it "records a cover-related catalog update separately from the wake-up job" do
    game = create(:game)
    GameCachePurge.delete_all
    expect { game.touch }.to have_enqueued_job(GameCachePurgeJob)
    expect(GameCachePurge.pluck(:game_id)).to eq([ game.public_id ])
    generation = GameCachePurge.sole.generation

    Game.transaction do
      game.update!(title: "A change that rolls back")
      raise ActiveRecord::Rollback
    end
    expect(GameCachePurge.sole.generation).to eq(generation)
  end

  it "coalesces game tags and holds the cooldown for updates received in flight" do
    described_class.mark(game_id: "castlevania-iii")
    travel 4.seconds
    described_class.mark(game_id: "castlevania-iii")
    described_class.mark(game_id: "the-legend-of-zelda")
    allow(CdnService).to receive(:purge) do |tags:|
      requests << [ Time.current, tags ]
      if requests.one?
        described_class.mark(game_id: "castlevania-iii")
        described_class.mark(game_id: "mega-man-2")
        travel 2.seconds
      end
    end

    described_class.flush

    expect(requests).to eq([
      [ started_at + 10.seconds, %w[game-castlevania-iii game-the-legend-of-zelda] ],
      [ started_at + 32.seconds, %w[game-castlevania-iii game-mega-man-2] ]
    ])
    expect(GameCachePurge).not_to exist
    expect(Time.current).to eq(started_at + 52.seconds)
  end

  it "retains tags on failure and obeys the persisted cooldown on a later execution" do
    described_class.mark(game_id: "castlevania-iii")
    allow(CdnService).to receive(:purge) do |tags:|
      requests << [ Time.current, tags ]
      raise CdnService::PurgeFailed if requests.one?
    end

    expect { described_class.flush }.to raise_error(CdnService::PurgeFailed)
    expect(GameCachePurge.pluck(:game_id)).to eq([ "castlevania-iii" ])
    described_class.flush

    expect(requests.map(&:first)).to eq([ started_at + 10.seconds, started_at + 30.seconds ])
    expect(GameCachePurge).not_to exist
  end

  it "splits a bulk catalog edit at Cloudflare's per-request limit" do
    101.times { |index| described_class.mark(game_id: "game-#{index}") }

    described_class.flush

    expect(requests.map { |time, tags| [ time, tags.size ] }).to eq([
      [ started_at + 10.seconds, 100 ], [ started_at + 30.seconds, 1 ]
    ])
    expect(GameCachePurge).not_to exist
  end
end
