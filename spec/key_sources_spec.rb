# frozen_string_literal: true

require 'chefspec'
require_relative '../libraries/helpers'

describe Users::Helpers do
  subject(:helper) { Object.new.extend(described_class) }

  it 'handles empty bodies and TLS errors without returning partial results' do
    client = double(get: nil)
    allow(Chef::HTTP).to receive(:new).and_return(client)
    expect { helper.keys_from_url('https://keys.example.org/dev') }.to raise_error(RuntimeError, /Empty HTTP body/)
    allow(client).to receive(:get).and_raise(OpenSSL::SSL::SSLError, 'connection failed')
    expect { helper.keys_from_url('https://keys.example.org/dev') }.to raise_error(RuntimeError, /Unable to fetch public keys from keys.example.org$/)
  end

  it 'stops before rendering keys if an HTTPS source fails' do
    response = double
    allow(Chef::HTTP).to receive(:new).with('https://keys.example.org').and_return(response)
    allow(response).to receive(:get).and_raise(Net::HTTPClientException.new('unavailable', nil))
    expect { helper.keys_from_url('https://keys.example.org/dev') }.to raise_error(RuntimeError, /Unable to fetch public keys from keys.example.org$/)
  end
end

describe 'users_manage public key sources' do
  platform 'ubuntu'
  step_into :users_manage
  recipe do
    users_manage 'staff' do
      create_supplementary_groups true
      users [{
        id: 'dev', groups: %w(staff extra), ssh_private_key: 'fixture',
        ssh_keys: ['local', 'https://keys.example.org/team', 'remote'],
        authorized_keys_owner: 'root', authorized_keys_group: 'staff', authorized_keys_mode: '0640'
      }]
    end
  end

  before do
    stub_command('getent group staff').and_return(false)
    allow(Chef::HTTP).to receive(:new).and_call_original
    allow(Chef::HTTP).to receive(:new).with('https://keys.example.org').and_return(double(get: "remote\r\n\nlocal\n"))
  end

  it 'preserves order and uses explicit file settings' do
    is_expected.to create_template('/home/dev/.ssh/authorized_keys').with(owner: 'root', group: 'staff', mode: '0640', variables: { ssh_keys: %w(local remote) })
    is_expected.to create_template('/home/dev/.ssh/id_rsa').with(sensitive: true)
    is_expected.to create_group('extra').with(append: true, members: ['dev'])
  end
end
