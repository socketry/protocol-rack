# frozen_string_literal: true

# Released under the MIT License.
# Copyright, 2025-2026, by Samuel Williams.

require "sus/fixtures/console"

require "protocol/http/request"
require "protocol/rack/adapter/rack2"
require "protocol/rack/adapter/rack31"

describe Protocol::Rack::Adapter::Rack31 do
	include Sus::Fixtures::Console::CapturedLogger
	
	with "#call" do
		let(:app) {->(env){[200, {}, []]}}
		let(:adapter) {subject.new(app)}
		
		let(:body) {Protocol::HTTP::Body::Buffered.new}
		let(:request) {Protocol::HTTP::Request.new("https", "example.com", "GET", "/", "http/1.1", Protocol::HTTP::Headers[{"accept" => "text/html"}], body)}
		let(:response) {adapter.call(request)}
		
		with "rack.protocol response header" do
			let(:app) {->(env){[200, {"rack.protocol" => "websocket"}, []]}}
			
			it "can make a response with the specified protocol" do
				expect(response.protocol).to be == "websocket"
			end
		end
		
		with "set-cookie headers that has multiple values" do
			let(:app) {->(env){[200, {"set-cookie" => ["a=b", "x=y"]}, []]}}
			
			it "can make a response newline separated headers" do
				expect(response.headers["set-cookie"]).to be == ["a=b", "x=y"]
			end
		end
		
		with "content-length header" do
			let(:app) {->(env){[200, {"content-length" => "10"}, ["1234567890"]]}}
			
			it "removes content-length header" do
				expect(response.headers).not.to be(:include?, "content-length")
			end
		end
		
		with "connection: close header" do
			let(:app) {->(env){[200, {"connection" => "close"}, []]}}
			
			it "removes content-length header" do
				expect(response.headers).not.to be(:include?, "connection")
			end
		end
		
		with "body that responds to #to_path" do
			let(:fake_file) {Array.new}
			let(:app) {->(env){[200, {}, fake_file]}}
			
			it "should generate file body" do
				expect(fake_file).to receive(:to_path).and_return("/dev/null")
				
				expect(response.body).to be(:kind_of?, Protocol::HTTP::Body::File)
			end
			
			with "206 partial response status" do
				let(:app) {->(env){[200, {}, fake_file]}}
				
				it "should not modify partial responses" do
					expect(response.body).to be(:kind_of?, Protocol::HTTP::Body::Buffered)
				end
			end
		end
		
		with "a non-empty body" do
			let(:body) {Protocol::HTTP::Body::Buffered.wrap("Hello World!")}
			
			it "should return an empty body" do
				env = adapter.make_environment(request)
				expect(env).to have_keys(Protocol::Rack::RACK_INPUT)
			end
		end
		
		with "a request that has response finished callbacks" do
			let(:callback) {->(env, status, headers, error){}}
			let(:app) {->(env){env["rack.response_finished"] << callback; [200, {}, ["Hello World!"]]}}
			
			it "should call the callbacks" do
				expect(callback).to receive(:call)
				
				expect(response).to be(:success?)
				expect(response.read).to be == "Hello World!"
			end
		end
	end
end

[Protocol::Rack::Adapter::Rack2, Protocol::Rack::Adapter::Rack3, Protocol::Rack::Adapter::Rack31].each do |adapter_class|
	describe adapter_class do
		let(:adapter) {subject.new(->(env){[200, {}, []]})}
		
		def environment_for(authority)
			adapter.make_environment(Protocol::HTTP::Request.new("http", authority, "GET", "/", "HTTP/1.1"))
		end
		
		it "splits an IPv6 authority into the server name and port" do
			expect(environment_for("[::1]:9292")).to have_keys("SERVER_NAME" => be == "[::1]", "SERVER_PORT" => be == "9292")
		end
		
		it "does not set a server port for an IPv6 authority without one" do
			env = environment_for("[::1]")
			
			expect(env).to have_keys("SERVER_NAME" => be == "[::1]")
			expect(env).not.to have_keys("SERVER_PORT")
		end
		
		["example.com", "[::1]"].each do |host|
			it "does not set a server port for an authority with an empty port", unique: host do
				env = environment_for("#{host}:")
				
				expect(env).to have_keys("SERVER_NAME" => be == host)
				expect(env).not.to have_keys("SERVER_PORT")
			end
		end
	end
end
