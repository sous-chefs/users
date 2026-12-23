# users_manage

Manages operating system groups, users, home directories, and SSH key files from an explicit array
of user hashes or data bag search results.

## Actions

| Action    | Description                                |
|-----------|--------------------------------------------|
| `:create` | Creates the group and matching users       |
| `:remove` | Removes matching users marked for removal  |

## Properties

| Property               | Type          | Default   | Description                                      |
|------------------------|---------------|-----------|--------------------------------------------------|
| `group_name`           | String        | name      | Group name to manage                             |
| `home_base`            | String        | platform  | Base path for users without an explicit home     |
| `group_id`             | Integer       | nil       | Numeric group id                                 |
| `users`                | Array         | `[]`      | User hashes to evaluate for the managed group    |
| `cookbook`             | String        | `'users'` | Cookbook containing SSH key templates            |
| `manage_nfs_home_dirs` | true, false   | `true`    | Manage home files when the home is on NFS        |
| `system`               | true, false   | `false`   | Create the managed group as a system group       |
| `data_bag`             | String        | nil       | Deprecated; pass data bag search results instead |

Each record needs a groups array and a username or id. The resource checks all records
before changing accounts. Pass search results to users when using a data bag.

Set shell to a path or a map such as `{ ubuntu: '/bin/bash', mac_os_x: '/bin/zsh', default: '/bin/sh' }`.
Lookup checks the platform, then the platform family, then the default. An unavailable shell
falls back to /bin/sh. The home_base property changes the base for calculated paths.
On macOS the account provider still chooses the account home.

## Examples

### Create users from an array

```ruby
managed_users = [
  {
    id: 'deploy',
    groups: ['sysadmin'],
    shell: '/bin/bash',
    ssh_keys: ['ssh-ed25519 AAAA... deploy@example'],
  },
]

users_manage 'sysadmin' do
  group_id 2300
  users managed_users
  action :create
end
```

### Create users from a data bag

```ruby
users_manage 'sysadmin' do
  group_id 2300
  users search('users', '*:*')
  action :create
end
```

### Remove users marked for removal

```ruby
users_manage 'retired' do
  users [
    {
      id: 'olduser',
      action: 'remove',
      groups: ['retired'],
      manage_home: true,
      force: true,
    },
  ]
  action :remove
end
```

## Supplementary groups and authorized keys

Use an absolute `home_base` without parent references. A trailing slash is
optional. Explicit user home paths still take precedence.

Set `manage_supplementary_groups false` when another system manages secondary
memberships. Only membership of the selected group is updated. This overrides
`create_supplementary_groups` and leaves existing secondary memberships intact.
The default is true. Primary group creation is unaffected.

Set `create_supplementary_groups true` to create missing groups listed by matching users.
Existing members are preserved. By default only existing supplementary groups are updated.

Set `authorized_keys_owner`, `authorized_keys_group` and `authorized_keys_mode` on a user
record to override the authorized keys file settings. The defaults remain the account
owner, its usual group and mode `0600`. These options do not change the .ssh directory.

HTTPS key sources and local entries are combined in order. Exact duplicate lines are
removed. An HTTP error stops the converge before replacing the authorized keys file.
An empty successful response contributes no keys.
Use public URLs without secrets. HTTP retries can log request URLs.
