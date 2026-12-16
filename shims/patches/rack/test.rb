# frozen_string_literal: true

# Corundum: a program gets rack-test's classes that others refer to (strong
# parameters permit an UploadedFile), not its test session.
require "rack/test/uploaded_file"
