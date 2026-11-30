require "rails_helper"

RSpec.describe GameCachePurgeService do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:started_at) { Time.zone.local(2026, 11, 30, 12) }
  let(:requests) { [] }

  before do
    travel_to started_at
    allow(Rails.application.config.x).to receive(:cdn_purge).and_return(true)
    allow(CdnService).to receive(:purge) do |tags:|
      requests << [ Time.current, tags ]
    end
  end

  it "records a catalog update for the scheduled job and rolls it back with the write" do
    game = create(:game)
    GameCachePurge.delete_all

    expect { game.touch }.not_to have_enqueued_job(GameCachePurgeJob)
    expect(GameCachePurge.pluck(:game_id)).to eq([ game.public_id ])
    generation = GameCachePurge.sole.generation

    Game.transaction do
      game.update!(title: "A change that rolls back")
      raise ActiveRecord::Rollback
    end
    expect(GameCachePurge.sole.generation).to eq(generation)
  end

  it "coalesces game tags and keeps updates received during a purge for the next run" do
    described_class.mark(game_id: "castlevania-iii")
    described_class.mark(game_id: "castlevania-iii")
    described_class.mark(game_id: "the-legend-of-zelda")
    allow(CdnService).to receive(:purge) do |tags:|
      requests << [ Time.current, tags ]
      if requests.one?
        described_class.mark(game_id: "castlevania-iii")
        described_class.mark(game_id: "mega-man-2")
      end
    end

    described_class.flush
    travel 30.seconds
    described_class.flush
    travel 30.seconds
    described_class.flush

    expect(requests).to eq([
      [ started_at, %w[game-castlevania-iii game-the-legend-of-zelda] ],
      [ started_at + 1.minute, %w[game-castlevania-iii game-mega-man-2] ]
    ])
    expect(GameCachePurge).not_to exist
  end

  it "retains tags on failure and keeps the spacing across a minute boundary" do
    travel 55.seconds
    described_class.mark(game_id: "castlevania-iii")
    allow(CdnService).to receive(:purge) do |tags:|
      requests << [ Time.current, tags ]
      raise CdnService::PurgeFailed if requests.one?
    end

    expect { described_class.flush }.to raise_error(CdnService::PurgeFailed)
    expect(GameCachePurge.pluck(:game_id)).to eq([ "castlevania-iii" ])
    travel 5.seconds
    described_class.flush
    travel 1.minute
    described_class.flush

    expect(requests.map(&:first)).to eq([ started_at + 55.seconds, started_at + 2.minutes ])
    expect(GameCachePurge).not_to exist
  end

  it "limits each run to 100 tags and skips requests when no tags are pending" do
    described_class.flush
    101.times { |index| described_class.mark(game_id: "game-#{index}") }

    described_class.flush
    expect(GameCachePurge.count).to eq(1)
    travel 1.minute
    described_class.flush

    expect(requests.map { |time, tags| [ time, tags.size ] }).to eq([
      [ started_at, 100 ], [ started_at + 1.minute, 1 ]
    ])
    expect(GameCachePurge).not_to exist
  end
end
