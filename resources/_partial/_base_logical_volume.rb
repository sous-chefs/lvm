# frozen_string_literal: true

#
# Shared properties for logical volume resources (logical_volume, thin_pool,
# thin_volume, thin_pool_meta_data).
#

property :lv_name,
          String,
          name_property: true,
          description: 'Name of the logical volume'

property :group,
          String,
          description: 'Volume group name the logical volume belongs to'

property :lv_params,
          String,
          description: 'Additional parameters for lvcreate/lvextend'

property :size,
          String,
          regex: /^(\d+[kKmMgGtTpPeE]|(\d{1,2}|100)%(FREE|VG|PVS)|\d+)$/,
          description: 'Size of the logical volume'

property :filesystem,
          String,
          description: 'File system type (e.g. ext2, ext3, ext4, xfs)'

property :filesystem_params,
          String,
          description: 'Additional parameters for mkfs'

property :mount_point,
          [String, Hash],
          coerce: proc { |value| value.is_a?(Hash) ? value.transform_keys(&:to_sym) : value },
          callbacks: {
            ': location must be an absolute path!' => proc { |value|
              location = value.is_a?(Hash) ? value[:location] : value
              location.is_a?(String) && location.match?(%r{\A/[^\0\r\n]*\z})
            },
            ': mode must be octal' => proc { |value|
              !value.is_a?(Hash) || !value.key?(:mode) || /\A0[0-7]{3}\z/.match?(value[:mode].to_s)
            },
            ': mount_now and persist must be booleans' => proc { |value|
              !value.is_a?(Hash) || %i(mount_now persist).all? { |key| [true, false].include?(value.fetch(key, true)) }
            },
          },
          description: 'Mount point for the logical volume (String or Hash with :location, :options, :dump, :pass, :mode, :persist, :mount_now)'

property :ignore_skipped_cluster,
          [true, false],
          default: false,
          description: 'Whether to ignore skipped cluster VGs during LVM commands'
