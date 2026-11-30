# Backups the server cannot delete

Date: 2026-11-29. Branch: `feat/backup-object-lock`.

## The problem with the old script

`deploy/backup-offsite.sh` used to do two jobs: upload tonight's encrypted dump, then delete copies older than 30 days. To delete, the server needed a storage key with delete rights. Anyone who takes over the server takes that key too, and can wipe every backup in one command. Ransomware does exactly this before it shows itself.

## The fix: move deleting to the storage side

The script now only uploads. Old copies leave through two settings at Backblaze B2:

1. **Object Lock with 30 days of retention.** A locked file cannot be deleted or overwritten by anyone, the account owner included, until its lock runs out.
2. **A lifecycle rule** that removes copies after 31 days, one day after the lock ends.

The server's key gets list and write rights only, no delete. A separate key for the Mac can only list and read, so the Mac can pull copies home but cannot change them.

## How the test proved it

Test case 5 used to expect the 40-day-old copy to be removed. It now expects it to stay. Running the new test against the **old** script failed (the old script deleted the copy), and against the new script it passed all 22 checks. A test that fails on the old code is the proof that it can catch the bug.

## What is still unproven

No real B2 bucket was used. Whether rclone works with exactly these key rights gets checked on the first real night after Jay sets up the account.

## Where this sits in the 3-2-1-1-0 rule

Three copies, two kinds of media, one off-site, **one that cannot be changed** (this change), and zero errors when a restore is tested. The immutable copy is the part this branch adds.
