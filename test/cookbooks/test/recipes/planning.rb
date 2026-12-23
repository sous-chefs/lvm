# frozen_string_literal: true

planner = Object.new.extend(LVMCookbook)
plan = planner.normalized_mount_spec('location' => '/srv/data', 'persist' => false)
plan[:extents] = planner.requested_extents('5M', 4 * 1024 * 1024)

file '/tmp/lvm-plan.json' do
  content JSON.generate(plan)
end
