# frozen_string_literal: true

# Released under the MIT License.
# Copyright, 2022-2026, by Samuel Williams.

require "timeout"
require "protocol/rack/body/enumerable"

require "sus/fixtures/async/scheduler_context"

describe Protocol::Rack::Body::Enumerable do
	with "empty body" do
		let(:body) {subject.new([], nil)}
		
		it "should be empty?" do
			expect(body).to be(:empty?)
		end
	end
	
	with "single string body" do
		let(:body) {subject.new(["Hello World"], nil)}
		
		it "should not be empty?" do
			expect(body).not.to be(:empty?)
		end
	end
	
	with "#read" do
		let(:body) {subject.new(["Hello", " ", "World"], 11)}
		
		it "returns chunks in order" do
			expect(body.read).to be == "Hello"
			expect(body.read).to be == " "
			expect(body.read).to be == "World"
			expect(body.read).to be_nil
			expect(body.read).to be_nil
		end
		
		it "returns nil when exhausted" do
			body.read
			body.read
			body.read
			expect(body.read).to be_nil
		end
		
		it "returns nil to the body from each yield" do
			values = []
			body = subject.new(Class.new{define_method(:each){|&block| values << block.call("Hello")}}.new, 5)
			
			expect(body.read).to be == "Hello"
			expect(body.read).to be_nil
			expect(values).to be == [nil]
		end
		
		it "can be read from different fibers" do
			expect(body.read).to be == "Hello"
			expect(Fiber.new{body.read}.resume).to be == " "
			expect(body.read).to be == "World"
		end
		
		it "can't be read from a different thread partway through" do
			expect(body.read).to be == "Hello"
			
			thread = Thread.new do
				body.read
			rescue FiberError => error
				error
			end
			
			expect(thread.join(1)&.value).to be_a(FiberError)
		ensure
			thread&.kill
		end
		
		it "returns nil after being closed partway through" do
			expect(body.read).to be == "Hello"
			body.close
			
			expect(body.read).to be_nil
		end
		
		it "closes the wrapped body when closed partway through" do
			closed = false
			body = subject.new(Rack::BodyProxy.new(["Hello", " ", "World"]){closed = true}, 11)
			
			expect(body.read).to be == "Hello"
			body.close
			
			expect(closed).to be == true
		end
		
		with "a body that raises" do
			let(:failing) do
				Class.new do
					def each
						yield "Hello"
						raise "Bad Enumerable"
					end
				end
			end
			
			let(:body) {subject.new(failing.new, nil)}
			
			include Sus::Fixtures::Async::SchedulerContext
			
			it "raises the error to the reader" do
				expect(body.read).to be == "Hello"
				expect{body.read}.to raise_exception(RuntimeError, message: be =~ /Bad Enumerable/)
			end
			
			it "does not enumerate the body again after the error" do
				body.read
				expect{body.read}.to raise_exception(RuntimeError)
				
				expect(body.read).to be_nil
			end
		end
		
		with "a body that raises StopIteration" do
			let(:stopping) do
				Class.new do
					def each
						yield "Hello"
						raise StopIteration
					end
				end
			end
			
			let(:body) {subject.new(stopping.new, nil)}
			
			it "treats it as the end of the body" do
				expect(body.read).to be == "Hello"
				expect(body.read).to be_nil
				expect(body.read).to be_nil
			end
		end
		
		with "a body that raises an exception that is not a StandardError" do
			let(:failing) do
				Class.new do
					def each
						yield "Hello"
						raise Interrupt
					end
				end
			end
			
			let(:body) {subject.new(failing.new, nil)}
			
			include Sus::Fixtures::Async::SchedulerContext
			
			it "raises the exception to the reader" do
				expect(body.read).to be == "Hello"
				expect{body.read}.to raise_exception(Interrupt)
			end
		end
		
		with "a reader that is interrupted" do
			include Sus::Fixtures::Async::SchedulerContext
			
			let(:events) {[]}
			
			def body_for(&block)
				subject.new(Class.new{define_method(:each, &block)}.new, nil)
			end
			
			it "interrupts the body when the reader is stopped" do
				events = self.events
				body = body_for do |&block|
					block.call("Hello")
					sleep
				ensure
					events << :ensure
				end
				
				reader = Async{2.times{body.read}}
				reader.stop
				
				expect(events).to be == [:ensure]
			end
			
			it "interrupts a nested fiber when the reader is stopped" do
				events = self.events
				body = body_for do |&block|
					Fiber.new do
						block.call("Hello")
						sleep
					ensure
						events << :nested
					end.resume
				ensure
					events << :ensure
				end
				
				reader = Async{2.times{body.read}}
				reader.stop
				
				expect(events).to be == [:nested, :ensure]
			end
			
			it "interrupts the body again if it is still waiting" do
				events = self.events
				body = body_for do |&block|
					block.call("Hello")
					sleep
				ensure
					begin
						sleep
					ensure
						events << :ensure
					end
				end
				
				expect(body.read).to be == "Hello"
				
				expect do
					Async::Task.current.with_timeout(0.02) do
						Async::Task.current.with_timeout(0.01) do
							body.read
						end
					end
				end.to raise_exception(Async::TimeoutError)
				
				expect(events).to be == [:ensure]
			end
			
			it "interrupts the body if it was closed while the reader was waiting" do
				events = self.events
				body = body_for do |&block|
					block.call("Hello")
					sleep
				ensure
					events << :ensure
				end
				
				reader = Async{2.times{body.read}}
				body.close
				reader.stop
				
				expect(events).to be == [:ensure]
			end
			
			it "does not enumerate the body again after the interruption" do
				body = body_for do |&block|
					block.call("Hello")
					sleep
				end
				
				expect(body.read).to be == "Hello"
				expect{Async::Task.current.with_timeout(0.01){body.read}}.to raise_exception(Async::TimeoutError)
				expect(body.read).to be_nil
			end
			
			it "interrupts the body after a nested fiber has finished" do
				events = self.events
				body = body_for do |&block|
					Fiber.new{block.call("Hello")}.resume
					sleep
				ensure
					events << :ensure
				end
				
				expect(body.read).to be == "Hello"
				expect{Async::Task.current.with_timeout(0.01){body.read}}.to raise_exception(Async::TimeoutError)
				expect(events).to be == [:ensure]
			end
			
			it "interrupts the body with a fiber error" do
				events = self.events
				body = body_for do |&block|
					block.call("Hello")
					sleep
				ensure
					events << :ensure
				end
				
				expect(body.read).to be == "Hello"
				expect{Async::Task.current.with_timeout(0.01, FiberError){body.read}}.to raise_exception(FiberError)
				expect(events).to be == [:ensure]
			end
			
			it "does not prevent the thread from being killed" do
				body = body_for do |&block|
					block.call("Hello")
					sleep
				end
				
				thread = Thread.new do
					2.times{body.read}
					:finished
				end
				
				Thread.pass until thread.stop?
				thread.kill
				
				expect(thread.join(1)).to be == thread
				expect(thread.value).to be_nil
			end
			
			it "can continue if the body handles the interruption" do
				body = body_for do |&block|
					block.call("Hello")
					sleep
				rescue Async::TimeoutError
					block.call("World")
				end
				
				expect(body.read).to be == "Hello"
				expect(Async::Task.current.with_timeout(0.01){body.read}).to be == "World"
				expect(body.read).to be_nil
			end
		end
		
		with "a body that continues without a reader" do
			include Sus::Fixtures::Async::SchedulerContext
			
			def body_for(&block)
				subject.new(Class.new{define_method(:each, &block)}.new, nil)
			end
			
			# The reader is doing something else, e.g. writing to a slow client, and must not be resumed by the body.
			def busy(duration = 0.02)
				clock = Process::CLOCK_MONOTONIC
				start = Process.clock_gettime(clock)
				sleep(duration)
				
				expect(Process.clock_gettime(clock) - start).to be >= duration
			end
			
			it "buffers chunks from several tasks" do
				body = body_for do |&block|
					2.times.map do |index|
						Async do
							sleep(0.001 * index)
							block.call("Hello")
							block.call("World")
						end
					end.each(&:wait)
				end
				
				chunks = [body.read]
				busy
				
				while chunk = body.read
					chunks << chunk
				end
				
				expect(chunks.sort).to be == ["Hello", "Hello", "World", "World"]
			end
			
			it "raises an error from the body in the next read" do
				body = body_for do |&block|
					Timeout.timeout(0.001){block.call("Hello")}
				end
				
				expect(body.read).to be == "Hello"
				busy
				
				expect{body.read}.to raise_exception(Timeout::Error)
				expect(body.read).to be_nil
			end
			
			it "returns buffered chunks before raising an error" do
				body = body_for do |&block|
					Timeout.timeout(0.001){block.call("Hello")}
				rescue Timeout::Error
					block.call("World")
					raise "Failed!"
				end
				
				expect(body.read).to be == "Hello"
				busy
				
				expect(body.read).to be == "World"
				expect{body.read}.to raise_exception(RuntimeError, message: be =~ /Failed!/)
			end
			
			it "remains finished when a suspended task is stopped" do
				task = nil
				body = body_for do |&block|
					task = Async{block.call("Hello")}
					sleep(0.001)
				end
				
				expect(body.read).to be == "Hello"
				busy
				
				# The body has finished, but the task is still suspended after yielding the chunk:
				task.stop
				
				expect(Async::Task.current.with_timeout(0.1){body.read}).to be_nil
			end
			
			it "stops producing chunks after being closed" do
				count = 0
				tasks = []
				body = body_for do |&block|
					2.times do
						tasks << Async do
							loop do
								count += 1
								block.call("Hello")
								sleep(0.001)
							end
						rescue IOError
							# The body was closed.
						end
					end
					
					tasks.each(&:wait)
				end
				
				expect(body.read).to be == "Hello"
				body.close
				busy
				
				# Each task can produce at most one chunk after being closed:
				expect(count).to be <= 4
			ensure
				tasks&.each(&:stop)
			end
			
			it "does not interrupt the body while it is waiting for something else" do
				duration = nil
				body = body_for do |&block|
					task = Async{block.call("Hello")}
					sleep(0.001)
					task.stop
					
					start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
					sleep(0.05)
					duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
					
					block.call("World")
				end
				
				expect(body.read).to be == "Hello"
				busy
				
				expect(body.read).to be == "World"
				expect(duration).to be >= 0.05
				expect(body.read).to be_nil
			end
			
			it "continues waiting if the reader is resumed by something else" do
				body = body_for do |&block|
					block.call("Hello")
					sleep(0.01)
					block.call("World")
				end
				
				expect(body.read).to be == "Hello"
				
				reader = Fiber.current
				Async {Fiber.scheduler.unblock(nil, reader)}
				
				expect(body.read).to be == "World"
			end
			
			it "can't be read by several tasks at once" do
				body = body_for do |&block|
					sleep(0.01)
					block.call("Hello")
				end
				
				reader = Async{body.read}
				
				expect{body.read}.to raise_exception(FiberError, message: be =~ /already being read/)
				expect(reader.wait).to be == "Hello"
			end
		end
		
		with "a body that yields from a nested fiber" do
			let(:nested) do
				Class.new do
					def each(&block)
						Fiber.new do
							block.call("Hello")
							block.call(" ")
						end.resume
						
						block.call("World")
					end
				end
			end
			
			let(:body) {subject.new(nested.new, 11)}
			
			it "returns every chunk" do
				expect(body.read).to be == "Hello"
				expect(body.read).to be == " "
				expect(body.read).to be == "World"
				expect(body.read).to be_nil
			end
		end
	end
	
	with "#each" do
		let(:bad_enumerable) do
			Enumerator.new do |yielder|
				raise "Bad Enumerable"
			end
		end
		
		let(:body) {subject.new(bad_enumerable, 1)}
		
		it "closes the body when the block raises an error" do
			expect(body).to receive(:close)
			
			expect do
				body.each do |chunk|
					# Ignore...
				end
			end.to raise_exception(RuntimeError, message: be =~ /Bad Enumerable/)
		end
		
		it "does not enumerate after being closed" do
			body = subject.new(["Hello World"], 11)
			body.close
			
			chunks = []
			body.each{|chunk| chunks << chunk}
			
			expect(chunks).to be(:empty?)
		end
	end
	
	with "#call" do
		let(:bad_callable) do
			proc do |stream|
				raise "Bad Callable"
			end
		end
		
		let(:body) {subject.new(bad_callable, 1)}
		
		it "streams the body" do
			expect(body).to receive(:close)
			
			expect do
				body.call(nil)
			end.to raise_exception(RuntimeError, message: be =~ /Bad Callable/)
		end
	end
	
	with ".wrap" do
		it "calls close on body proxy" do
			closed = false
			rack_body = Rack::BodyProxy.new(["Hello", "World"]) do
				closed = true
			end
			
			wrapped = subject.wrap(rack_body)
			
			# Consume the body
			chunks = []
			wrapped.each{|chunk| chunks << chunk}
			
			# The close callback should have been called
			expect(closed).to be == true
		end
	end
end
