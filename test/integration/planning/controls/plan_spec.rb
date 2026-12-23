# frozen_string_literal: true

describe json('/tmp/lvm-plan.json') do
  its('location') { should eq '/srv/data' }
  its('persist') { should eq false }
  its('extents') { should eq 2 }
end
