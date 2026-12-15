# Backup Scripts

This directory contains the backup utility for home and system directories.

## Available Scripts

### manzolo-backup-home (mbackup)

Professional backup solution with incremental backups using rsync. Supports multiple directories with exclusions and detailed reporting.

**Features:**
- Incremental backup support
- Multiple source directories (/home, /etc, /var)
- Exclusion patterns (caches, temp files, etc.)
- Sudo support for root-owned files
- Progress reporting with statistics
- Dry-run mode for testing
- Verbose logging
- Beautiful colored output

**Usage:**
```bash
sudo manzolo-backup-home <destination_disk> [username] [options]
# Or using the mapped alias:
sudo mbackup <destination_disk> [username] [options]
```

**Options:**
- `--dry-run`: Test run without actual copying
- `--verbose`: Detailed output
- `--help`: Show help message

**Example:**
```bash
# Backup current user's home
sudo mbackup /media/backup myusername

# Dry run to see what would be backed up
sudo mbackup /media/backup myusername --dry-run

# Verbose output
sudo mbackup /media/backup myusername --verbose
```

**Requirements:**
- Root privileges
- rsync installed
- Sufficient disk space on destination

**Backed Up Directories:**
- `/home/<username>`
- `/etc` (system configuration)
- `/var` (application data, logs)

**Exclusions:**
- Browser caches (.cache/google-chrome, .cache/mozilla, etc.)
- Node.js modules (node_modules)
- Python caches (__pycache__)
- Temporary files
- Thumbnails
- Trash folders

**Configuration:**
Default configuration can be customized via `backup.conf` file in the script directory.

**Logs:**
Backup logs are stored in `/var/log/backup/`
