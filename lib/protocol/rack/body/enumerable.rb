# frozen_string_literal: true

# Released under the MIT License.
# Copyright, 2022-2026, by Samuel Williams.

require "protocol/http/body/readable"
require "protocol/http/body/buffered"
require "protocol/http/body/file"

require_relative "../adapter/version"

module Protocol
	module Rack
		module Body
			# Wraps a Rack response body that responds to `each`.
			# The body must only yield `String` values and may optionally respond to `close`.
			# This class provides both streaming and buffered access to the response body.
			class Enumerable < ::Protocol::HTTP::Body::Readable
				# The content-length header key.
				CONTENT_LENGTH = "content-length".freeze
				
				if Adapter::VERSION >= "3"
					# Wraps a Rack response body into an {Enumerable} instance.
					# If the body is an Array, its total size is calculated automatically.
					# 
					# @parameter body [Object] The Rack response body that responds to `each`.
					# @parameter length [Integer] Optional content length of the response body.
					# @returns [Enumerable] A new enumerable body instance.
					def self.wrap(body, length = nil)
						if body.respond_to?(:to_ary)
							# This avoids allocating an enumerator, which is more efficient:
							return ::Protocol::HTTP::Body::Buffered.new(body.to_ary, length)
						else
							return self.new(body, length)
						end
					end
				else
					def self.wrap(body, length = nil)
						# Rack 2 does not specify or implement `to_ary` behaviour correctly, so the best we can do is check if it's an Array directly:
						if body.is_a?(Array)
							# This avoids allocating an enumerator, which is more efficient:
							return ::Protocol::HTTP::Body::Buffered.new(body, length)
						else
							return self.new(body, length)
						end
					end
				end
				
				# Initialize the enumerable body wrapper.
				# 
				# @parameter body [Object] The Rack response body that responds to `each`.
				# @parameter length [Integer] The content length of the response body.
				def initialize(body, length)
					@length = length
					@body = body
					
					# Chunks which have been produced but not yet read. There is usually at most one, but there is no limit if the body continues without a reader, e.g. several tasks yielding chunks.
					@chunks = []
					
					# The error raised by the body, if any.
					@error = nil
					
					# The fiber to continue for the next chunk, `nil` before the body is enumerated, or `false` after it is finished.
					@fiber = nil
					
					# Whether `@fiber` is paused until the next read, rather than waiting for something else, e.g. `sleep`.
					@paused = true
					
					# The fiber which is waiting for the next chunk, if any.
					@reader = nil
				end
				
				# @attribute [Object] The wrapped Rack response body.
				attr :body
				
				# @attribute [Integer] The total size of the response body in bytes.
				attr :length
				
				# Check if the response body is empty.
				# A body is considered empty if its length is 0 or if it responds to `empty?` and is empty.
				# 
				# @returns [Boolean] True if the body is empty.
				def empty?
					@length == 0 or (@body.respond_to?(:empty?) and @body.empty?)
				end
				
				# Check if the response body can be read immediately.
				# A body is ready if it's an Array or responds to `to_ary`.
				# 
				# @returns [Boolean] True if the body can be read immediately.
				def ready?
					body.is_a?(Array) or body.respond_to?(:to_ary)
				end
				
				# Close the response body.
				# If the body responds to `close`, it will be called.
				# 
				# @parameter error [Exception] Optional error that occurred during processing.
				def close(error = nil)
					if body = @body
						@body = nil
						if body.respond_to?(:close)
							body.close
						end
					end
					
					super
				end
				
				# Enumerate the response body.
				# Each chunk yielded must be a String.
				# The body is automatically closed after enumeration.
				# 
				# @yields {|chunk| ...}
				# 	@parameter chunk [String] A chunk of the response body.
				def each(&block)
					@body&.each(&block)
				rescue => error
					raise
				ensure
					self.close(error)
				end
				
				# Check if the body is a streaming response.
				# A body is streaming if it doesn't respond to `each`.
				# 
				# @returns [Boolean] True if the body is streaming.
				def stream?
					!@body.respond_to?(:each)
				end
				
				# Stream the response body to the given stream.
				# The body is automatically closed after streaming.
				# 
				# @parameter stream [Object] The stream to write the body to.
				def call(stream)
					@body.call(stream)
				rescue => error
					raise
				ensure
					self.close(error)
				end
				
				# Read the next chunk from the response body.
				# Returns nil when there are no more chunks.
				# 
				# The body is enumerated in a fiber of its own, which adds chunks to a buffer. Unlike `Enumerator#next`, which relies on `Fiber.yield`, this includes chunks the body yields from inside a fiber it created.
				# 
				# If the reader is interrupted while waiting for the body, e.g. the task is stopped, the body is interrupted too.
				# 
				# @returns [String | Nil] The next chunk or nil if there are no more chunks.
				def read
					raise FiberError, "The body is already being read!" if @reader
					return nil if @body.nil?
					
					# The reader could be resumed by something other than the body, so check again:
					wait while @chunks.empty? and @fiber != false
					
					# The body could be closed while waiting:
					return nil if @body.nil?
					
					return @chunks.shift unless @chunks.empty?
					
					if error = @error
						@error = nil
						raise error
					end
				end
				
				# Get a string representation of the body.
				# 
				# @returns [String] A string describing the body's class and length.
				def inspect
					"\#<#{self.class} length=#{@length.inspect} body=#{@body.class}>"
				end
				
				private
				
				# Continue the body, and wait for it to produce a chunk or finish.
				def wait
					@fiber ||= Fiber.new do
						enumerate
						
						# This can't be in an `ensure` block, otherwise it would cancel `Thread#kill`.
						@reader&.transfer
					end
					
					@reader = Fiber.current
					
					if @paused
						@fiber.transfer
					else
						# The body was resumed by something other than `read`, and will resume the reader when it produces a chunk or finishes:
						sleep
					end
				rescue Exception => interruption
					raise unless @fiber
					
					# Unlike `Fiber#resume`, an interruption of the reader is not raised in the body, so do that explicitly:
					begin
						@fiber.raise(interruption)
					rescue FiberError
						# The body can't be interrupted, e.g. it has not started or belongs to a different thread.
						# The cause is given explicitly, as it would otherwise be the current error, which was itself caused by the interruption. JRuby doesn't allow circular causes.
						raise interruption, cause: interruption.cause
					rescue Exception => interruption
						@fiber ? retry : raise
					end
				ensure
					@reader = nil
				end
				
				def enumerate
					fiber = Fiber.current
					@paused = false
					
					@body.each do |chunk|
						# The body could continue after being closed, e.g. several tasks yielding chunks, but nothing can read them:
						raise IOError, "The body was closed!" if @body.nil?
						
						@chunks << chunk
						
						# Nothing is waiting if the body was resumed by something other than `read`, e.g. a timeout, or another task yielding a chunk. In that case, the chunk is buffered for the next read:
						if @reader
							# The body may yield from a nested fiber, which must be the one to continue:
							@fiber = Fiber.current
							@paused = true
							
							begin
								@reader.transfer
							ensure
								# The body is running again, unless it has already finished:
								@fiber = fiber if @fiber
								@paused = false
							end
						end
						
						nil
					end
				rescue StopIteration
					# As with `Enumerator#next`, this is the end of the body.
				rescue Exception => error
					@error = error
				ensure
					@fiber = false
				end
			end
		end
	end
end
