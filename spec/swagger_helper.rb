require "rails_helper"

RSpec.configure do |config|
  config.openapi_root = Rails.root.join("swagger").to_s
  config.openapi_specs = {
    "v1/swagger.yaml" => {
      openapi: "3.0.3",
      info: { title: "Arcadary service API", version: "v1",
        description: "Anonymous NES catalog reads and authenticated media uploads. Lookup requests disclose the file checksum and caller's IP to the service and CDN." },
      paths: {},
      components: {
        securitySchemes: { private_service_basic: { type: :http, scheme: :basic } },
        schemas: {
          UploadFile: McpUploadToolsService::FILE.deep_transform_values { |value| value == [ "string", "null" ] ? "string" : value }.then do |schema|
            schema[:properties][:sha256][:nullable] = true
            schema
          end,
          Upload: McpUploadToolsService::UPLOAD.merge(properties: McpUploadToolsService::UPLOAD.fetch(:properties).merge(
            rejection_reason: { type: "string", nullable: true }, files: { type: "array", items: { "$ref" => "#/components/schemas/UploadFile" } }
          ))
        }
      },
      servers: [ { url: "/" } ]
    }
  }
  config.openapi_format = :yaml
end
