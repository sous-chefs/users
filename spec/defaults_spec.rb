# frozen_string_literal: true

require 'chefspec'

describe 'users_manage defaults' do
  platform 'ubuntu'
  step_into :users_manage
  context 'with platform shells' do
    recipe do
      users_manage 'staff' do
        home_base '/srv/team'
        users [
          { id: 'team', groups: ['staff'], shell: { ubuntu: '/bin/bash', default: '/bin/sh' } },
          { id: 'custom', groups: ['staff'], home: '/custom', shell: '/bin/sh' },
        ]
      end
    end
    it 'selects platform settings and keeps explicit home and scalar shell' do
      stub_command('getent group staff').and_return(false)
      is_expected.to create_user('team').with(home: '/srv/team/team', shell: '/bin/bash')
      is_expected.to create_user('custom').with(home: '/custom', shell: '/bin/sh')
    end
  end

  context 'with data bag search records' do
    recipe do
      record = Chef::DataBagItem.from_hash('id' => 'searched', 'groups' => ['staff'])
      users_manage 'staff' do
        users [record]
      end
    end

    it 'accepts the objects returned by search' do
      stub_command('getent group staff').and_return(false)
      is_expected.to create_user('searched')
    end
  end

  context 'with missing groups' do
    recipe do
      users_manage 'staff' do
        users [{ id: 'ok', groups: ['staff'] }, { id: 'invalid' }]
      end
    end
    it 'rejects the last entry before any group commands' do
      expect { chef_run }.to raise_error(ArgumentError, /users\[1\].*groups/)
    end
  end

  context 'with missing username' do
    recipe do
      users_manage 'staff' do
        users [{ groups: ['staff'] }]
        action :remove
      end
    end
    it 'reports the missing identifier before removal' do
      expect { chef_run }.to raise_error(ArgumentError, /users\[0\].*username/)
    end
  end

  context 'with only deprecated input' do
    recipe do
      users_manage 'staff' do
        data_bag 'people'
      end
    end
    it 'explains how to supply users' do
      stub_command('getent group staff').and_return(false)
      allow(Chef::Log).to receive(:warn)
      expect(Chef::Log).to receive(:warn).with(/pass search results/)
      chef_run
    end
  end

  context 'with a trailing slash and externally managed supplementary groups' do
    recipe do
      users_manage 'staff' do
        home_base '/srv/team/'
        manage_supplementary_groups false
        create_supplementary_groups true
        users [{ id: 'dev', groups: %w(staff external) }]
      end
    end

    it 'joins paths once and manages membership only for the selected group' do
      stub_command('getent group staff').and_return(false)
      is_expected.to create_user('dev').with(home: '/srv/team/dev')
      is_expected.to manage_group('staff').with(members: ['dev'], append: true)
      is_expected.not_to create_group('external')
      is_expected.not_to manage_group('external')
    end
  end

  ['relative', '/srv/../other', ''].each do |base|
    context "with invalid home_base #{base.inspect}" do
      recipe do
        users_manage 'staff' do
          home_base base
          users [{ id: 'dev', groups: ['staff'] }]
        end
      end

      it 'fails before creating accounts' do
        expect { chef_run }.to raise_error(ArgumentError, /home_base/)
      end
    end
  end
end
