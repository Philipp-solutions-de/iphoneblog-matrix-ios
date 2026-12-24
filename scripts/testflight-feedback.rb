#!/usr/bin/env ruby
# frozen_string_literal: true

# Reads what testers sent from TestFlight (screenshots with a comment, and crashes) for the beta
# and the live app, and writes it to one encrypted file. GET requests only.
#
#   scripts/testflight-feedback.rb <output file>
#
# This repository is public, and so are its run logs and artifacts:
# - The log shows counts only. An error shows its kind and HTTP status, never an address, an ID
#   or an answer's text.
# - The tester's name and email are never asked for (the fields are named one by one below).
# - The file is encrypted for .github/testflight-feedback.pem. The private key is not on GitHub.
#   To read it:  openssl cms -decrypt -binary -inform DER -inkey <key> -in <file> | tar x
#
# Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8_BASE64. scripts/test-testflight-feedback.py
# sets ASC_API (a server on 127.0.0.1) and FEEDBACK_CERT too.

require "base64"
require "fileutils"
require "json"
require "net/http"
require "openssl"
require "tmpdir"
require "uri"

ROOT = File.expand_path("..", __dir__)
API = URI(ENV.fetch("ASC_API", "https://api.appstoreconnect.apple.com"))
CERT = ENV.fetch("FEEDBACK_CERT", File.join(ROOT, ".github/testflight-feedback.pem"))
LOCAL = API.host == "127.0.0.1"
FIELDS = %w[createdDate comment deviceModel osVersion locale appUptimeInMilliseconds connectionType
            batteryPercentage diskBytesAvailable deviceFamily build].freeze
KINDS = { "betaFeedbackScreenshotSubmissions" => FIELDS + ["screenshots"],
          "betaFeedbackCrashSubmissions" => FIELDS }.freeze

# A failure whose text is safe to show in a public log.
class Stop < StandardError; end

def token
  key = OpenSSL::PKey::EC.new(Base64.decode64(ENV.fetch("ASC_KEY_P8_BASE64")))
  now = Time.now.to_i
  parts = [{ alg: "ES256", kid: ENV.fetch("ASC_KEY_ID"), typ: "JWT" },
           { iss: ENV.fetch("ASC_ISSUER_ID"), iat: now, exp: now + 600, aud: "appstoreconnect-v1" }]
  text = parts.map { |part| Base64.urlsafe_encode64(JSON.generate(part), padding: false) }.join(".")
  der = key.sign(OpenSSL::Digest.new("SHA256"), text)
  raw = OpenSSL::ASN1.decode(der).value.map { |n| n.value.to_s(2).rjust(32, "\0") }.join
  "#{text}.#{Base64.urlsafe_encode64(raw, padding: false)}"
end

# The only place that talks to a server. The key goes to Apple's API alone, not to the
# address of a picture.
def get(uri, what, auth: true)
  raise Stop, "#{what}: not an https address" unless uri.scheme == "https" || (LOCAL && uri.host == API.host)
  raise Stop, "#{what}: another server" if auth && [uri.host, uri.port] != [API.host, API.port]

  request = Net::HTTP::Get.new(uri)
  request["Authorization"] = "Bearer #{token}" if auth
  Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 20, read_timeout: 60) do |http|
    http.request(request)
  end
end

def json(path, what, query = {})
  uri = URI.join(API, path)
  uri.query = URI.encode_www_form(query) unless query.empty?
  response = get(uri, what)
  raise Stop, "#{what}: HTTP #{response.code}" unless response.code == "200"

  JSON.parse(response.body)
end

def bundle_id(app)
  File.read(File.join(ROOT, "brand/#{app}.env"))[/^BUNDLE_ID="?([^"\n]+)"?/, 1] or raise Stop, "#{app}: no BUNDLE_ID"
end

def submissions(app_id, kind, fields, what)
  page = json("/v1/apps/#{app_id}/#{kind}", what,
              "fields[#{kind}]" => fields.join(","), "fields[builds]" => "version",
              "include" => "build", "sort" => "-createdDate", "limit" => 200)
  all = []
  loop do
    builds = (page["included"] || []).select { |i| i["type"] == "builds" }
                                     .to_h { |b| [b["id"], b.dig("attributes", "version")] }
    page["data"].each do |entry|
      # Only the named fields, whatever else an answer may carry one day.
      item = (entry["attributes"] || {}).slice(*fields)
      item["build"] = builds[entry.dig("relationships", "build", "data", "id")]
      all << [entry["id"], item]
    end
    following = page.dig("links", "next") or break
    page = json(following, what)
  end
  all
end

def save_pictures(item, folder, name)
  pictures = item.delete("screenshots") || []
  item["pictures"] = pictures.each_with_index.map do |picture, i|
    response = get(URI(picture["url"]), "screenshot", auth: false)
    next "missing (HTTP #{response.code})" unless response.code == "200"

    file = "#{name}-#{i + 1}.#{response["Content-Type"].to_s.include?("png") ? "png" : "jpg"}"
    File.binwrite(File.join(folder, file), response.body)
    file
  end
end

def save_crash_log(id, item, folder, name)
  uri = URI.join(API, "/v1/betaFeedbackCrashSubmissions/#{id}/crashLog")
  response = get(uri, "crash log")
  text = JSON.parse(response.body).dig("data", "attributes", "logText") if response.code == "200"
  return item["log"] = "missing (HTTP #{response.code})" unless text

  item["log"] = "#{name}.crash"
  File.write(File.join(folder, item["log"]), text)
end

def read_app(app, folder)
  FileUtils.mkdir_p(folder)
  found = json("/v1/apps", "#{app}: app", "filter[bundleId]" => bundle_id(app), "fields[apps]" => "bundleId")
  record = found["data"].find { |a| a.dig("attributes", "bundleId") == bundle_id(app) }
  raise Stop, "#{app}: no app record" unless record

  files = 0
  missing = 0
  counts = KINDS.map do |kind, fields|
    crash = kind.include?("Crash")
    list = submissions(record["id"], kind, fields, "#{app}: #{crash ? "crashes" : "screenshots"}")
    items = list.each_with_index.map do |(id, item), i|
      name = format("%s-%03d", crash ? "crash" : "screenshot", i + 1)
      crash ? save_crash_log(id, item, folder, name) : save_pictures(item, folder, name)
      saved = crash ? [item["log"]] : item["pictures"]
      gone = saved.count { |s| s.start_with?("missing") }
      missing += gone
      files += saved.size - gone
      { "name" => name }.merge(item)
    end
    File.write(File.join(folder, "#{crash ? "crashes" : "screenshots"}.json"), JSON.pretty_generate(items))
    items.size
  end
  puts "#{app}: #{counts[0]} with screenshots, #{counts[1]} crashes; #{files} files read, #{missing} missing"
end

def main(output)
  Dir.mktmpdir do |folder|
    %w[beta live].each { |app| read_app(app, File.join(folder, app)) }
    tar = File.join(folder, "all.tar")
    system("tar", "cf", tar, "-C", folder, "beta", "live", out: File::NULL, err: File::NULL) or raise Stop, "tar failed"
    system("openssl", "cms", "-encrypt", "-binary", "-aes-256-gcm", "-outform", "DER", "-in", tar, "-out", output,
           "-recip", CERT, "-keyopt", "rsa_padding_mode:oaep", out: File::NULL, err: File::NULL) or raise Stop, "encryption failed"
  end
  puts "encrypted"
end

begin
  abort "usage: scripts/testflight-feedback.rb <output file>" unless ARGV.size == 1
  main(ARGV[0])
rescue Stop => e
  abort "stopped: #{e.message}"
rescue StandardError => e
  # Its message may carry an address or a piece of an answer.
  abort "stopped: #{e.class}"
end
