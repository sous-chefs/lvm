# frozen_string_literal: true

provides :lvm_logical_volume
unified_mode true

default_action :create

use '_partial/_base_logical_volume'

property :physical_volumes,
          [String, Array],
          description: 'Physical volumes to use for creation'

property :stripes,
          Integer,
          callbacks: {
            'must be greater than 0' => proc { |value| value > 0 },
          },
          description: 'Number of stripes for the volume'

property :stripe_size,
          Integer,
          callbacks: {
            'must be a power of 2' => proc { |value| (Math.log2(value) % 1) == 0 },
          },
          description: 'Stripe size'

property :mirrors,
          Integer,
          callbacks: {
            'must be greater than 0' => proc { |value| value > 0 },
          },
          description: 'Number of mirrors for the volume'

property :contiguous,
          [true, false],
          description: 'Whether to use contiguous allocation policy'

property :readahead,
          [Integer, String],
          equal_to: [*2..120, 'auto', 'none'],
          description: 'Read ahead sector count of the logical volume'

property :take_up_free_space,
          [true, false],
          description: 'Whether the LV should take up the remainder of free space on the VG'

property :wipe_signatures,
          [true, false],
          default: false,
          description: 'Whether to automatically wipe any preexisting signatures'

property :remove_mount_point,
          [true, false],
          description: 'Whether to remove the mount location/directory on :remove action'

action :create do
  install_filesystem_deps

  name = new_resource.lv_name
  group = new_resource.group
  fs_type = new_resource.filesystem
  fs_params = new_resource.filesystem_params
  device_name = "/dev/mapper/#{to_dm_name(group)}-#{to_dm_name(name)}"
  updates = []

  lv = find_lv(name, group)

  # Create the logical volume
  if lv.nil?
    command = create_command
    lvm_raw(command)
    updates << true
  else
    lv_attr = lv['lv_attr'] || ''
    # lv_attr character 5 is volume state: 'a' = active
    if lv_attr[4] == 'a'
      Chef::Log.info "Logical volume '#{name}' already exists and active. Not creating..."
    else
      Chef::Log.info "Logical volume '#{name}' already created and inactive. Activating now..."
      lvm_raw("lvchange -a y #{device_name}")
      updates << true
    end
  end

  # If file system is specified, format the logical volume
  if fs_type.nil? || fs_type.casecmp?('raw')
    Chef::Log.info 'File system type is not set. Not formatting...'
  elsif device_formatted?(device_name, fs_type)
    Chef::Log.info "Volume '#{device_name}' is already formatted. Not formatting..."
  else
    shell_out!("yes | mkfs -t #{fs_type} #{fs_params} #{device_name}")
    updates << true
  end

  # If the mount point is specified, mount the logical volume
  if new_resource.mount_point
    mount_spec = normalized_mount_spec(new_resource.mount_point)

    # Create the mount point
    dir_resource = directory mount_spec[:location] do
      mode mount_spec.fetch(:mode, '0755').to_s
      owner 'root'
      group 'root'
      recursive true
      action :nothing
      not_if { Pathname.new(mount_spec[:location]).mountpoint? }
    end
    dir_resource.run_action(:create)
    updates << dir_resource.updated?

    # Mount the logical volume
    mount_resource = mount mount_spec[:location] do
      options mount_spec[:options]
      dump mount_spec[:dump]
      pass mount_spec[:pass]
      device device_name
      fstype fs_type
      action :nothing
    end
    if mount_spec.fetch(:mount_now, true)
      mount_resource.run_action(:mount)
      updates << mount_resource.updated?
    end
    if mount_spec.fetch(:persist, true)
      mount_resource.run_action(:enable)
      updates << mount_resource.updated?
    end
  end
  new_resource.updated_by_last_action(updates.any?)
end

# Action to resize LV to specified size
action :resize do
  name = new_resource.lv_name
  group = new_resource.group

  ext_info = vg_extent_info(group)
  pe_size = ext_info[:extent_size]
  pe_free = ext_info[:free_count]
  pe_count = ext_info[:extent_count]

  lv = find_lv(name, group)
  raise "Logical volume '#{name}' does not exist in volume group '#{group}'" if lv.nil?

  lv_size_cur = lv['lv_size'].to_i / pe_size

  lv_size = new_resource.size
  lv_size = '100%FREE' if new_resource.respond_to?(:take_up_free_space) && new_resource.take_up_free_space

  if /\A(\d{1,2}|100)%(FREE|VG|PVS)\z/.match?(lv_size)
    percent, type = lv_size.scan(/(\d{1,2}|100)%(FREE|VG|PVS)/).first

    lv_size_req = case type
                  when 'VG'
                    extent_share(percent, pe_count)
                  when 'FREE'
                    raise('Cannot percentage based off free space') unless new_resource.take_up_free_space
                    lv_size_cur + extent_share(percent, pe_free)
                  else
                    raise("Invalid type #{type} for resize. You can only resize using an explicit size, percentage of VG or by setting take_up_free_space to true")
                  end
  else
    lv_size_req = requested_extents(lv_size, pe_size)
  end

  raise("Error trying to extend logical volume #{name} beyond the capacity of volume group #{group}") if !thin_volume? && (lv_size_req - lv_size_cur) > pe_free

  # don't resize if the current size is greater than or equal to the target size
  if lv_size_cur >= lv_size_req
    Chef::Log.debug "Logical volume #{name} in volume group #{group} already at requested size"
  else
    Chef::Log.debug "Resizing logical volume #{name} from #{lv_size_cur} pe to #{lv_size_req} pe with #{pe_free} pe left in volume group #{group}"

    command = resize_command(lv_size_req)
    lvm_raw(command)

    # broadcast that we did a resize
    new_resource.updated_by_last_action true
  end
end

# The remove action
action :remove do
  install_filesystem_deps

  name = new_resource.lv_name
  group = new_resource.group
  mount_pt = new_resource.mount_point
  device_name = "/dev/mapper/#{to_dm_name(group)}-#{to_dm_name(name)}"
  updates = []

  # If the mount point is specified, umount the logical volume
  if mount_pt
    mount_spec = normalized_mount_spec(mount_pt)

    # Umount the logical volume
    mount_resource = mount mount_spec[:location] do
      options mount_spec[:options]
      dump mount_spec[:dump]
      pass mount_spec[:pass]
      device device_name
      action :nothing
    end
    if mount_spec.fetch(:mount_now, true)
      mount_resource.run_action(:umount)
      updates << mount_resource.updated?
    end
    if mount_spec.fetch(:persist, true)
      mount_resource.run_action(:disable)
      updates << mount_resource.updated?
    end

    # If specified, remove the mount point
    if new_resource.remove_mount_point
      dir_resource = directory mount_spec[:location] do
        only_if { Dir.exist?(mount_spec[:location]) && Dir.empty?(mount_spec[:location]) }
        action :nothing
        not_if { Pathname.new(mount_spec[:location]).mountpoint? }
      end
      dir_resource.run_action(:delete)
      updates << dir_resource.updated?
    end
  end

  lv = find_lv(name, group)
  # Remove the logical volume
  if lv
    command = remove_command
    lvm_raw(command)
    updates << true
  else
    Chef::Log.info "Logical volume '#{name}' does not exist. Not removing..."
  end
  new_resource.updated_by_last_action(updates.any?)
end

action_class do
  include LVMCookbook

  def thin_volume?
    false
  end

  def install_filesystem_deps
    if platform_family?('suse') && /^ext/.match(new_resource.filesystem)
      Chef::Log.debug('Installing e2fsprogs to create the filesystem')
      package "e2fsprogs package for #{new_resource.lv_name}" do
        package_name 'e2fsprogs'
      end
    else
      Chef::Log.debug('Not installing any packages to configure the filesystem')
    end
  end

  def create_command
    size =
      case new_resource.size
      when /\d+[kKmMgGtTpPeE]/
        "--size #{new_resource.size}"
      when /(\d{1,2}|100)%(FREE|VG|PVS)/
        "--extents #{new_resource.size}"
      when /(\d+)/
        "--extents #{$1}" # rubocop:disable Style/PerlBackrefs
      end

    stripes = new_resource.stripes ? "--stripes #{new_resource.stripes}" : ''
    stripe_size = new_resource.stripe_size ? "--stripesize #{new_resource.stripe_size}" : ''
    mirrors = new_resource.mirrors ? "--mirrors #{new_resource.mirrors}" : ''
    contiguous = new_resource.contiguous ? '--contiguous y' : ''
    readahead = new_resource.readahead ? "--readahead #{new_resource.readahead}" : ''
    yes_flag = new_resource.wipe_signatures == true ? '--yes' : '-qq'
    lv_params = new_resource.lv_params
    name = new_resource.lv_name
    group = new_resource.group
    physical_volumes = [new_resource.physical_volumes].flatten.join ' ' if new_resource.physical_volumes

    "lvcreate #{size} #{stripes} #{stripe_size} #{mirrors} #{contiguous} #{readahead} #{lv_params} --name #{name} #{group} #{physical_volumes} #{yes_flag}"
  end

  def resize_command(lv_size_req)
    name = new_resource.lv_name
    group = new_resource.group
    device_name = "/dev/mapper/#{to_dm_name(group)}-#{to_dm_name(name)}"
    resize_fs =
      case new_resource.filesystem
      when /raw/i
        ''
      else
        '--resizefs'
      end
    stripes = new_resource.stripes ? "--stripes #{new_resource.stripes}" : ''
    stripe_size = new_resource.stripe_size ? "--stripesize #{new_resource.stripe_size}" : ''
    mirrors = new_resource.mirrors ? "--mirrors #{new_resource.mirrors}" : ''
    lv_params = new_resource.lv_params

    "lvextend -l #{lv_size_req} #{resize_fs} #{stripes} #{stripe_size} #{mirrors} #{device_name} #{lv_params}"
  end

  def remove_command
    lv_params = new_resource.lv_params
    name = new_resource.lv_name
    group = new_resource.group
    device_name = "/dev/mapper/#{to_dm_name(group)}-#{to_dm_name(name)}"

    "lvremove #{device_name} #{lv_params} --force"
  end
end
