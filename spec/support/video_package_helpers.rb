module VideoPackageHelpers
  def webm_bytes
    "\x1A\x45\xDF\xA3synthetic WebM chapter".b
  end

  def video_package_files
    {
      "chapters.vtt" => [ <<~VTT, "text/vtt" ],
        WEBVTT

        00:00:00.000 --> 00:00:01.250
        First chapter

        00:00:01.250 --> 00:00:02.500
        Second chapter
      VTT
      "chapter-001.webm" => [ webm_bytes, "video/webm" ],
      "chapter-002.webm" => [ webm_bytes, "video/webm" ]
    }
  end
end
