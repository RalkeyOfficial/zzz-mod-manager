# "Nothing was changed": when Zenith can't save a mod

Zenith keeps a small file inside every mod: `.zzz-mod-manager/metadata.json`. It holds the mod's description, its character, and which version you have.

Before an update, a reinstall or a patch, Zenith checks that it can save that file. If it can't, it stops there. **Your mod is exactly as it was**, and you can start the update again once the cause is gone.

The usual causes are a full drive, a file another program has open, and a folder that Zenith isn't allowed to change.

## The drive is full

1. Check the free space on the drive your mods are on, and on your system drive, where Zenith keeps saved versions.
2. In Zenith, open Settings and go to Storage. Clean up, Clear and Manage show what they remove before they remove it.
3. If updates were stopped, press Continue in Downloads. Then do what failed again: the update, the reinstall or the patch.

On Linux, a disk quota gives the same message with space still free. `quota -s` shows yours.

## The download couldn't be saved

If an update stopped while it was still downloading and the drive has room, Zenith may not be able to write to its own `downloads` folder.

1. In Zenith, open Settings, then About, and open the app data folder.
2. Close any program that has the `downloads` folder in it open. [The file is open in another program](#the-file-is-open-in-another-program) lists the usual ones.
3. Check that you may change the `downloads` folder. Follow [Zenith isn't allowed to change the folder](#zenith-isnt-allowed-to-change-the-folder), and use the `downloads` folder wherever it says the mod's folder.
4. Look in your virus scanner's history. If it removed the file, it says so there.

## The file is open in another program

This happens mostly on Windows.

1. Close any text editor, archive program or File Explorer window that has the mod's folder open.
2. Pause OneDrive, Dropbox or another sync program if your mods are in a folder it syncs.
3. Wait a minute and try again. A virus scanner can hold a file for a moment after it changes.
4. Still blocked? Restart the computer and update the mod before you open anything else.

To see which program it is on Windows, install Microsoft PowerToys, right-click `metadata.json` and choose **Unlock with File Locksmith**.

## Zenith isn't allowed to change the folder

**On Windows**

1. Right-click the mod's folder, choose Properties, clear **Read-only** and apply it to everything inside.
2. If your mods are in `Program Files`, move them to a folder of your own, and pick the new folder in Settings.
3. If Windows Security blocks Zenith, open Ransomware protection, then **Allow an app through Controlled folder access**, and add Zenith.

**On Linux**

1. Run `ls -ld` on the mod's `.zzz-mod-manager` folder. It should be yours, with a `w` in the first group, as in `drwxr-xr-x`.
2. If the `w` is missing, add it with `chmod -R u+w "<the mod's folder>"`.
3. If the folder belongs to another user, such as `root`, make it yours with `sudo chown -R "$USER" "<the mod's folder>"`.
4. If every mod has the problem, the drive may be mounted read-only. This is common with a Windows drive after Windows was hibernated: start Windows and shut it down fully.

## "The files are in, but Zenith couldn't save that"

The check passed, and saving failed afterwards. The new files are in the mod's folder, but Zenith still lists what was there before.

1. Fix the cause with the steps above.
2. Open the mod's page, then History, and restore the version from before. If the message names another mod the patch went into, use that mod's page.
3. Do the update, the reinstall or the patch again.

Don't skip step 2 when the mod has a patch. Zenith would work from the old list, and could lose the patch's files.

## Still stuck?

[Open an issue](https://github.com/RalkeyOfficial/zzz-mod-manager/issues/new) and say what the message was, which system you use, and where your mods are stored.
