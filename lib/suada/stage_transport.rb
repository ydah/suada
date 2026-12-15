# frozen_string_literal: true

module Suada
  module StageTransport
    def self.serve(stage, request, response, controller:, seat: "controller")
      response["Cache-Control"] = "no-store"
      response.content_type = "application/json"
      if request.path.to_s.end_with?("/runs")
        return response.status = 403 unless controller && seat == "controller" && request.request_method == "GET"

        response.body = JSON.generate(stage.history)
      elsif request.request_method == "GET"
        response.body = JSON.generate(stage.snapshot(controller: controller && !request.query.key?("audience")))
      else
        return response.status = 403 unless controller && request.request_method == "POST" && request["origin"] == "http://#{request["host"]}"
        return response.status = 415 unless request["content-type"] == "application/json"
        return response.status = 413 if request["content-length"].to_i > RemoteSession::MAX_BYTES

        body = +""
        request.body do |chunk|
          return response.status = 413 if body.bytesize + chunk.bytesize > RemoteSession::MAX_BYTES

          body << chunk
        end
        response.body = JSON.generate(stage.command(JSON.parse(body), seat:))
      end
    rescue JSON::ParserError, ArgumentError, KeyError
      response.status = 400
    end
  end
end
