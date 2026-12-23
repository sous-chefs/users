# frozen_string_literal: true

require 'chefspec'
require_relative '../libraries/helpers'

RSpec.describe Users::Helpers do
  subject(:helper) { Object.new.extend(described_class) }

  it 'checks the nearest existing parent with spaces as one argument' do
    allow(helper).to receive(:platform_family?).with('mac_os_x').and_return(false)
    allow(File).to receive(:exist?).and_call_original
    allow(File).to receive(:exist?).with('/home/team members').and_return(true)
    expect(helper).to receive(:shell_out).with('stat', '-f', '-L', '-c', '%T', '--', '/home/team members').and_return(double(stdout: "nfs\n", exitstatus: 0))
    expect(helper.fs_remote?('/home/team members/new')).to be(true)
  end

  it 'uses the most specific macOS mount and respects path boundaries' do
    allow(helper).to receive(:platform_family?).with('mac_os_x').and_return(true)
    mounts = "server:/home on /Users/Team Space (nfs, nodev)\ndisk on /Users/Team Space/local (apfs, local)\n"
    allow(helper).to receive(:shell_out).with('/sbin/mount').and_return(double(stdout: mounts, exitstatus: 0))
    expect(helper.fs_remote?('/Users/Team Space/new')).to be(true)
    expect(helper.fs_remote?('/Users/Team Space/local/user')).to be(false)
    expect(helper.fs_remote?('/Users/Team Spaces')).to be(false)
  end
end

describe 'users_manage home controls' do
  platform 'ubuntu'
  step_into :users_manage
  recipe do
    users_manage 'staff' do
      users [
        { id: 'external', groups: ['staff'], manage_home: false, homedir_mode: '0750' },
        { id: 'automatic', groups: ['staff'] },
        { id: 'disabled', groups: ['staff'], home: '/dev/null', manage_home: true },
        { id: 'departed', groups: ['staff'], action: 'remove', manage_home: false },
      ]
      action [:remove, :create]
    end
  end

  it 'respects explicit opt-out and retains creation defaults' do
    stub_command('getent group staff').and_return(false)
    is_expected.to create_user('external').with(manage_home: false)
    is_expected.not_to create_directory('/home/external')
    is_expected.to create_user('automatic').with(manage_home: true)
    is_expected.to create_user('disabled').with(manage_home: false)
    is_expected.to remove_user('departed').with(manage_home: false)
  end
end

describe 'users_manage remote home removal' do
  platform 'ubuntu'
  step_into :users_manage
  recipe do
    users_manage 'staff' do
      users [{ id: 'departed', groups: ['staff'], action: 'remove', manage_home: true }]
      manage_nfs_home_dirs false
      action :remove
    end
  end

  it 'checks the actual home even if no home was declared' do
    allow(Etc).to receive(:getpwnam).and_call_original
    allow(Etc).to receive(:getpwnam).with('departed').and_return(double(dir: '/remote/departed'))
    allow_any_instance_of(Users::Helpers).to receive(:fs_remote?).with('/remote/departed').and_return(true)
    is_expected.to remove_user('departed').with(manage_home: false)
  end
end
