class CdnPurgeJob < ApplicationJob
  self.log_arguments = false
  retry_on CdnService::PurgeFailed, wait: :polynomially_longer, attempts: 12

  def perform(files: [], prefixes: [])
    CdnService.purge(files: files, prefixes: prefixes)
  end
end
