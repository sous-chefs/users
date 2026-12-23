# frozen_string_literal: true

#
# Cookbook:: users
# Resources:: manage
#
# Copyright:: 2011-2017, Eric G. Wolfe
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
require 'etc'

provides :users_manage
unified_mode true

property :group_name, String, description: 'name of the group to create, defaults to resource name', name_property: true
property :home_base, String, description: 'Base directory for accounts without an explicit home.'
property :group_id, Integer, description: 'numeric id of the group to create, default is to allow the OS to pick next.'
property :users, Array, description: 'Array of Hashes that contains all the users that you want to create with the users cookbook.', default: []
property :cookbook, String, description: 'name of the cookbook that the authorized_keys template should be found in.', default: 'users'
property :manage_supplementary_groups, [true, false], default: true
property :create_supplementary_groups, [true, false], default: false
property :manage_nfs_home_dirs, [true, false], description: 'specifies if home_dirs should be managed when they are located on a NFS share.', default: true
property :system, [true, false], description: 'specifies if the group should be a system group. See the -r option of groupadd', default: false
# Deprecated properties
property :data_bag, String, deprecated: 'The data_bag property has been deprecated, please see upgrading.md for more information. The property will be removed in the next major release.'

action :create do
  validate_users!
  base = new_resource.home_base || home_basedir
  unless base.start_with?('/') && !base.split('/').include?('..') && !base.match?(/[\0\r\n]/)
    raise ArgumentError, 'home_base must be an absolute directory without parent references or line breaks'
  end

  users_groups = {}
  users_groups[new_resource.group_name] = []

  # Create the group from the group property if it does not yet exist.
  #
  # The management of the members will be done in a seperate resource.
  #
  # Note that this is explicitly outside of the main user loop to accomodate
  # https://github.com/sous-chefs/users/issues/450 .
  group new_resource.group_name do
    if platform_family?('mac_os_x')
      gid new_resource.group_id unless gid_used?(new_resource.group_id)
      not_if "dscl . list /Groups/#{new_resource.group_name}"
    else
      gid new_resource.group_id
      not_if "getent group #{new_resource.group_name}"
    end
    system new_resource.system
  end

  # Loop through all the users in the users_hash
  # Break the loop if users is not in the specified group_name
  new_resource.users.each do |user|
    next unless user[:groups].include?(new_resource.group_name)
    next if user[:action] == 'remove'

    username = user[:username] || user[:id]
    groups = new_resource.manage_supplementary_groups ? user[:groups].uniq : [new_resource.group_name]
    groups.each do |group|
      users_groups[group] = [] unless users_groups.key?(group)
      users_groups[group] << username
    end

    # Set home to location in data bag,
    # or a reasonable default ($home_basedir/$user).
    home_dir = user[:home] || ::File.join(base, username)

    # check whether home dir is null
    manage_home = user[:manage_home] != false && manage_home_files?(home_dir)

    # The user block will fail if its primary group doesn't exist.
    # See the -g option limitations in man 8 useradd for an explanation.
    # This section should correct that without breaking functionality.

    # This creates a custom primary group if defined using the 'gid' and 'primary_group' keys
    group primary_gid(user) do
      if platform_family?('mac_os_x')
        gid user[:gid].to_i unless gid_used?(user[:gid].to_i) || new_resource.group_name == username
      else
        gid user[:gid].to_i
      end if user[:gid].is_a?(Numeric)
      append true
    end if creates_primary_group?(user)

    # This creates a username group, it needs to be notified by another block so that it doesnt attempt to add a user
    # that doesnt exist
    group username do
      if platform_family?('mac_os_x')
        gid user[:gid].to_i unless gid_used?(user[:gid].to_i) || new_resource.group_name == username
      else
        gid user[:gid].to_i
      end if user[:gid] && username_is_primary?(user)
      members username unless username_is_primary?(user)
      append true
      action :nothing
    end

    selected_shell = resolve_shell(user[:shell])
    # Create user object.
    # Do NOT try to manage null home directories.
    user username do
      uid user[:uid].to_i unless platform_family?('mac_os_x') || !user[:uid]
      if user[:gid] && !primary_gid(user).is_a?(Numeric)
        gid primary_gid(user)
      else
        gid get_default_group(user)
      end
      shell shell_is_valid?(selected_shell) ? selected_shell : '/bin/sh'
      comment user[:comment]
      password user[:password] if user[:password]
      salt user[:salt] if user[:salt]
      iterations user[:iterations] if user[:iterations]
      manage_home manage_home
      home home_dir unless platform_family?('mac_os_x')
      system user[:system] unless user[:system].nil?
      action :create
      if username_is_primary?(user)
        notifies :create, "group[#{username}]", :before
      elsif creates_user_group?(user)
        notifies :create, "group[#{username}]", :immediately
      end
    end

    if manage_home
      Chef::Log.debug("Managing home files for #{username}")
      directory home_dir do
        mode user[:homedir_mode]
      end if user[:homedir_mode]

      directory "#{home_dir}/.ssh" do
        recursive true
        owner user[:uid] ? user[:uid].to_i : username
        if user[:gid] && !primary_gid(user).is_a?(Numeric)
          group primary_gid(user)
        else
          group get_default_group(user)
        end
        mode '0700'
        not_if { user[:ssh_keys].nil? && user[:ssh_private_key].nil? && user[:ssh_public_key].nil? }
      end

      ssh_keys = Array(user[:ssh_keys]).flat_map do |key|
        key.start_with?('https://') ? keys_from_url(key) : [key]
      end.uniq

      # use the keyfile defined in the databag or fallback to the standard file in the home dir
      key_file = user[:authorized_keys_file] || "#{home_dir}/.ssh/authorized_keys"

      template key_file do
        source 'authorized_keys.erb'
        cookbook new_resource.cookbook
        owner user[:authorized_keys_owner] || (user[:uid] ? user[:uid].to_i : username)
        group user[:authorized_keys_group] || (user[:gid] && !primary_gid(user).is_a?(Numeric) ? primary_gid(user) : get_default_group(user))
        mode user[:authorized_keys_mode] || '0600'
        sensitive true
        # ssh_keys should be a combination of user['ssh_keys'] and any keys
        # returned from a specified URL
        variables ssh_keys: ssh_keys
        not_if { user[:ssh_keys].nil? }
      end

      if user[:ssh_public_key]
        pubkey_type = pubkey_type(user[:ssh_public_key])
        template "#{home_dir}/.ssh/id_#{pubkey_type}.pub" do
          source 'public_key.pub.erb'
          cookbook new_resource.cookbook
          owner user[:uid] ? user[:uid].to_i : username
          if user[:gid] && !primary_gid(user).is_a?(Numeric)
            group primary_gid(user)
          else
            group get_default_group(user)
          end
          mode '0400'
          variables public_key: user[:ssh_public_key]
        end
      end

      if user[:ssh_private_key]
        key_type = pubkey_type || 'rsa'
        template "#{home_dir}/.ssh/id_#{key_type}" do
          sensitive true
          source 'private_key.erb'
          cookbook new_resource.cookbook
          owner user[:uid] ? user[:uid].to_i : username
          if user[:gid] && !primary_gid(user).is_a?(Numeric)
            group primary_gid(user)
          else
            group get_default_group(user)
          end
          mode '0400'
          variables private_key: user[:ssh_private_key]
        end
      end
    else
      Chef::Log.debug("Not managing home files for #{username}")
    end
  end
  # Populating users to appropriates groups
  users_groups.each do |group, user|
    create_group = new_resource.create_supplementary_groups && group != new_resource.group_name
    group group do
      members user
      append true
      action(create_group ? :create : :manage)
    end
  end
end

action :remove do
  validate_users!
  new_resource.users.each do |user|
    next unless (user[:groups].include? new_resource.group_name) && (user[:action] == 'remove' unless user[:action].nil?)

    username = user[:username] || user[:id]
    remove_home = user[:manage_home] == true && user[:home] != '/dev/null' && removable_home?(username)
    user username do
      action :remove
      manage_home remove_home
      force user[:force] || false
    end
  end
end

action_class do
  include ::Users::Helpers
  include ::Users::OsxHelper

  def validate_users!
    if new_resource.data_bag && new_resource.users.empty?
      Chef::Log.warn('users_manage does not search data_bag automatically. Please pass search results to the users property.')
    end
    new_resource.users.each_with_index do |entry, index|
      unless entry.respond_to?(:keys) && entry[:groups].is_a?(Array)
        raise ArgumentError, "users[#{index}] must supply a groups array"
      end
      raise ArgumentError, "users[#{index}] requires username or id" if (entry[:username] || entry[:id]).to_s.strip.empty?
    end
  end

  def resolve_shell(value)
    return value unless value.is_a?(Hash)

    shells = value.transform_keys(&:to_s)
    shells[node['platform']] || shells[node['platform_family']] || shells['default']
  end

  def removable_home?(username)
    manage_home_files?(::Etc.getpwnam(username).dir)
  rescue ArgumentError
    false # The account no longer exists.
  end

  def manage_home_files?(home_dir)
    home_dir != '/dev/null' && (new_resource.manage_nfs_home_dirs || !fs_remote?(home_dir))
  end
end
