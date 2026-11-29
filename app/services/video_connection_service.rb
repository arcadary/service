class VideoConnectionService
  def self.connect(source_video_id:, target_video_id:, position: nil, label: nil)
    source = VideoService.find(video_id: source_video_id)
    target = VideoService.find(video_id: target_video_id)
    raise Video::InvalidConnection, "self" if source.id == target.id
    raise Video::InvalidConnection, "other_release" unless source.release_id == target.release_id
    raise Video::InvalidConnection, "other_kind" unless source.kind == target.kind

    VideoConnection.transaction do
      raise Video::InvalidConnection, "cycle" if reachable?(from: target, to: source)

      connections = source.connections.to_a
      connection = connections.find { |candidate| candidate.target_video_id == target.id } ||
        VideoConnection.new(source_video: source, target_video: target, position: connections.size)
      connection.update!(label: label)
      VideoService.place(records: connections | [ connection ], record: connection, position: position || connection.position)
    end
    source.release
  end

  def self.disconnect(source_video_id:, target_video_id:)
    source = VideoService.find(video_id: source_video_id)
    target = VideoService.find(video_id: target_video_id)
    VideoConnection.transaction do
      connection = source.connections.find_by(target_video_id: target.id)
      raise Video::NotFound unless connection

      connection.destroy!
      VideoService.arrange(records: source.connections.to_a)
    end
    source.release
  end

  def self.reachable?(from:, to:)
    edges = VideoConnection.joins(:source_video).where(videos: { release_id: from.release_id })
      .pluck(:source_video_id, :target_video_id).group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
    visited = Set.new
    queue = [ from.id ]
    until queue.empty?
      id = queue.shift
      return true if id == to.id

      queue.concat(edges.fetch(id, [])) if visited.add?(id)
    end
    false
  end
  private_class_method :reachable?
end
