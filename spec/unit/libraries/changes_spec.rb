# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../libraries/lvm'

describe 'LVM report and extent handling' do
  let(:helper) { Object.new.extend(LVMCookbook) }
  let(:pe) { 4 * 1024 * 1024 }

  it 'collects matching logical volumes from every report' do
    other = { 'lv_name' => 'logs', 'vg_name' => 'other' }
    expected = { 'lv_name' => 'logs', 'vg_name' => 'data' }
    output = { report: [{ lv: [other] }, { lv: [expected] }] }.to_json
    allow(helper).to receive(:shell_out!).and_return(double(stdout: output))
    expect(helper.find_lv('logs', 'data')).to eq(expected)
    expect(helper.list_lvs('data')).to eq([expected])
  end

  it 'rejects impossible extent counts before calculating capacity' do
    allow(helper).to receive(:find_vg).and_return('vg_extent_size' => '4096', 'vg_extent_count' => '1', 'vg_free_count' => '2')
    expect { helper.vg_extent_info('data') }.to raise_error(ArgumentError, /extent/)
  end

  it 'rounds requests up and keeps bare extents exact' do
    expect(helper.requested_extents('1K', pe)).to eq(1)
    expect(helper.requested_extents('5m', pe)).to eq(2)
    expect(helper.requested_extents('5', pe)).to eq(5)
  end

  it 'supports petabyte and exabyte sizes without floating point arithmetic' do
    expect(helper.requested_extents('2P', pe)).to eq(2**29)
    expect(helper.requested_extents('1e', pe)).to eq(2**38)
  end

  it 'rejects an incompatible filesystem even when the label matches' do
    allow(helper).to receive(:shell_out).and_return(double(stdout: 'LABEL="ext4" TYPE="xfs"', exitstatus: 0))
    expect { helper.device_formatted?('/dev/example', 'ext4') }.to raise_error(/xfs/)
  end

  it 'does not round down integer percentages twice' do
    expect(helper.extent_share('29', 100)).to eq(29)
    expect(helper.extent_share('33', 10)).to eq(3)
  end

  it 'refuses to format a device with an unknown signature' do
    allow(helper).to receive(:shell_out).and_return(double(stdout: 'PTTYPE="gpt"', exitstatus: 0))
    expect { helper.device_formatted?('/dev/example', 'xfs') }.to raise_error(/probe/)
  end

  it 'stops on probe errors' do
    allow(helper).to receive(:shell_out).and_return(double(stdout: '', exitstatus: 4))
    expect { helper.device_formatted?('/dev/example', 'xfs') }.to raise_error(/probe/)
  end
end

describe 'LVM policies' do
  platform 'ubuntu', '24.04'

  recipe do
    lvm_logical_volume 'logs' do
      group 'data'
      size '5M'
      mount_point 'location' => '/srv/logs', 'mode' => '0750', 'persist' => false, 'mount_now' => false
    end
    lvm_volume_group 'data' do
      physical_volumes ['/dev/example', '/dev/example']
    end
  end

  it 'normalizes string keys and supports separate lifecycle settings' do
    resource = chef_run.find_resource(:lvm_logical_volume, 'logs')
    expect(resource.mount_point).to include(location: '/srv/logs', mode: '0750', persist: false, mount_now: false)
    expect { resource.mount_point(location: 'relative') }.to raise_error(Chef::Exceptions::ValidationFailed)
    expect { resource.mount_point(location: '/srv/logs', mode: '7777') }.to raise_error(Chef::Exceptions::ValidationFailed)
  end

  it 'deduplicates devices' do
    expect(chef_run.find_resource(:lvm_volume_group, 'data').physical_volumes).to eq(['/dev/example'])
  end
end
