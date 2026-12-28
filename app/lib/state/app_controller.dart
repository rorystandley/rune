import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:notes_core/notes_core.dart';

import '../platform/age_signal_flow.dart';
import '../platform/audio_recorder.dart';
import '../platform/biometric_unlock_store.dart';
import 'app_settings.dart';

enum AppPhase { loading, needsCreation, locked, unlocked }

/// The single source of truth for app state. Wraps the pure-Dart [VaultService]
/// / [NotesRepository] / [ExportService] and adds UI concerns: the lock/unlock
/// state machine, auto-lock timer, current selection and search.
///
/// No secrets are logged here. Decrypted notes live only inside [repo] while
/// unlocked and are dropped on [lock].
class AppController extends ChangeNotifier {
  AppController({
    required this.vaultDir,
    required this.audioTempDir,
    required this.exportsDir,
    required this.settingsStore,
    required this.transcription,
    required this.recorder,
    BiometricUnlockStore? biometricUnlockStore,
    CryptoService? crypto,
    // Test seam: inject a store (e.g. one that fails writes). Named distinctly
    // from the `store` field so the field — not this nullable parameter — is
    // what the constructor body below resolves `store` to.
    VaultStore? initialStore,
    this.createKdfParams, // test seam: cheap params in tests, null = production
    AgeSignalFlow? ageSignalFlow,
  }) : biometricUnlockStore =
           biometricUnlockStore ?? const DisabledBiometricUnlockStore(),
       ageSignalFlow =
           ageSignalFlow ??
           AgeSignalFlow(
             api: const DeclaredAgeRangeApi(),
             settingsStore: settingsStore,
           ),
       store = initialStore ?? FileVaultStore(vaultDir) {
    final c = crypto ?? CryptoService();
    vault = VaultService(store: store, crypto: c);
    repo = NotesRepository(vault: vault, store: store);
    exporter = ExportService(store: store);
    importer = ImportService(store: store);
  }

  /// File-name prefix for a voice recording that should survive unlock.
  /// Other files in [audioTempDir] are removed on unlock, after a one-time
  /// pass that keeps any `voice-*.wav` already there.
  static const keptAudioFilePrefix = 'kept-';

  /// Non-secret marker written beside settings once pre-existing voice
  /// captures have been preserved. It holds no note text.
  static const voiceAudioMigrationMarkerName = 'voice_audio_migrated';

  final Directory vaultDir;
  final Directory audioTempDir;
  final Directory exportsDir;
  final SettingsStore settingsStore;

  /// On-device transcription engine, or `null` when this platform has no
  /// bundled engine (voice notes are then disabled rather than stubbed).
  final TranscriptionService? transcription;
  final AudioRecorderPort recorder;
  final BiometricUnlockStore biometricUnlockStore;
  final KdfParams? createKdfParams;
  final AgeSignalFlow ageSignalFlow;

  late final VaultStore store;
  late final VaultService vault;
  late final NotesRepository repo;
  late final ExportService exporter;
  late final ImportService importer;

  AppPhase _phase = AppPhase.loading;
  AppSettings _settings = const AppSettings();
  String _search = '';
  String? _selectedId;
  String? _unlockError;
  String? _biometricUnlockError;
  BiometricUnlockAvailability _biometricUnlockAvailability =
      const BiometricUnlockAvailability.unavailable(
        'Checking biometric unlock support.',
      );
  bool _biometricUnlockReady = false;
  bool _busy = false;

  /// True for a locked session the user has not locked in this process
  /// (the app was started locked). [lock] clears it. The unlock screen must
  /// not read the platform cache after a lock: on Android that cache stays
  /// unwrapped for the rest of the process, so an automatic read would put
  /// the notes back with no new gesture.
  bool _allowAutomaticBiometricUnlock = true;
  Timer? _autoLockTimer;

  AppPhase get phase => _phase;
  AppSettings get settings => _settings;
  String get search => _search;
  String? get selectedId => _selectedId;
  String? get unlockError => _unlockError;
  String? get biometricUnlockError => _biometricUnlockError;
  BiometricUnlockAvailability get biometricUnlockAvailability =>
      _biometricUnlockAvailability;
  String get biometricUnlockLabel => _biometricUnlockAvailability.label;
  bool get biometricUnlockAvailable => _biometricUnlockAvailability.isAvailable;
  bool get biometricUnlockReady => _biometricUnlockReady;
  bool get canUnlockWithBiometric =>
      _phase == AppPhase.locked && _biometricUnlockReady && !_busy;

  /// Whether the lock screen may ask the platform for the cached data key
  /// without a tap. False after [lock], including inactivity and
  /// lock-on-background. Still true when the app opens already locked.
  bool get allowsAutomaticBiometricUnlock =>
      _allowAutomaticBiometricUnlock && canUnlockWithBiometric;
  bool get busy => _busy;
  String get vaultLocation => store.description;

  List<Note> get visibleNotes => repo.search(_search);
  Note? get selectedNote =>
      _selectedId == null ? null : repo.getNote(_selectedId!);

  /// Soft-deleted notes, newest-deleted first — the Recently Deleted view.
  List<Note> get deletedNotes => repo.listDeleted();

  /// How long a note stays recoverable in Recently Deleted before it is purged.
  Duration get recentlyDeletedRetention =>
      NotesRepository.recentlyDeletedRetention;

  /// Loads settings and decides the initial phase: locked if a vault exists,
  /// otherwise the create-vault flow.
  Future<void> init() async {
    _settings = await settingsStore.load();
    final exists = await vault.vaultExists();
    _phase = exists ? AppPhase.locked : AppPhase.needsCreation;
    await _refreshBiometricUnlockState(vaultExists: exists, notify: false);
    notifyListeners();
  }

  // ---------------------------------------------------------------- vault ---

  Future<void> createVault(String passphrase) async {
    // Keyboard submit on the create screen does not check [busy]. A second
    // call while the first is still clearing biometric storage would see the
    // vault file, take the already-exists path, and lock the session the
    // first call is about to publish as unlocked.
    if (_busy) return;
    _setBusy(true);
    try {
      await vault.createVault(passphrase, kdfParams: createKdfParams);
      await repo.loadAll();
      // A new vault has no biometric cache. Opening the biometric-bound
      // keystore still throws on devices with no enrolled credential
      // ("At least one biometric must be enrolled"), including from delete.
      // That used to escape after vault.json was written, so the next tap
      // threw VaultAlreadyExistsException and the create screen never left.
      try {
        await _disableBiometricUnlock(saveSettings: true);
      } catch (_) {
        _settings = _settings.copyWith(
          biometricUnlockEnabled: false,
          biometricUnlockVaultBinding: null,
        );
        _biometricUnlockReady = false;
        try {
          await settingsStore.save(_settings);
        } catch (_) {
          // The vault is already usable if this preference write fails.
        }
      }
      await _enterUnlocked();
    } on VaultAlreadyExistsException {
      // The vault file is already on disk — often because an earlier attempt
      // in this session wrote it and then failed while touching biometric
      // storage. Drop the in-memory session and let the unlock screen open it.
      repo.clear();
      vault.lock();
      _selectedId = null;
      _search = '';
      _unlockError = null;
      _biometricUnlockError = null;
      _phase = AppPhase.locked;
      notifyListeners();
    } finally {
      _setBusy(false);
    }
  }

  /// Returns true on success; sets [unlockError] and returns false on a wrong
  /// passphrase.
  Future<bool> unlock(String passphrase) async {
    _setBusy(true);
    _unlockError = null;
    try {
      await vault.unlock(passphrase);
      await repo.loadAll();
      await _enterUnlocked();
      return true;
    } on WrongPassphraseException {
      _unlockError = 'Incorrect passphrase.';
      notifyListeners();
      return false;
    } finally {
      _setBusy(false);
    }
  }

  void lock() {
    _autoLockTimer?.cancel();
    _autoLockTimer = null;
    // A lock is not an unlock request. Leave this false for the rest of the
    // process so the screen that replaces the notes cannot read the cache.
    _allowAutomaticBiometricUnlock = false;
    repo.clear();
    vault.lock();
    _selectedId = null;
    _search = '';
    _unlockError = null;
    _biometricUnlockError = null;
    _phase = AppPhase.locked;
    notifyListeners();
    // Stop a capture that outlived the sheet. The returned path is the
    // in-progress file, never a recording the user already chose to keep.
    unawaited(_releaseActiveRecording());
  }

  Future<void> _enterUnlocked() async {
    // Preserve pre-existing captures before the sweep, and only sweep once
    // that pass has been recorded. Otherwise a rename that did not finish
    // would be deleted as a leftover.
    if (await _preservePreExistingVoiceAudio()) {
      await _removeLeftoverAudio();
    }
    _selectedId = null; // show the list; user picks a note
    _search = '';
    _unlockError = null;
    _phase = AppPhase.unlocked;
    _resetAutoLock();
    notifyListeners();
    // After notes are available. Never awaited: a hanging or failing age
    // request must not delay unlock or creation.
    unawaited(_requestAgeSignalAfterUnlock());
  }

  Future<void> _requestAgeSignalAfterUnlock() async {
    try {
      await ageSignalFlow.runAfterUnlock();
      final loaded = await settingsStore.load();
      if (loaded.ageSignalRequested && !_settings.ageSignalRequested) {
        _settings = _settings.copyWith(
          ageSignalRequested: true,
          ageSignalRequestedOn: loaded.ageSignalRequestedOn,
        );
      }
    } catch (_) {
      // Unlock already completed. A failed request records nothing.
    }
  }

  /// Stops the microphone if it is still running and deletes that capture.
  Future<void> _releaseActiveRecording() async {
    try {
      if (!await recorder.isRecording()) return;
      final path = await recorder.stop();
      await _deleteUnkeptAudio(path);
    } catch (_) {
      // Lock has already dropped note content. A failed stop is retried by
      // the next unlock sweep of [audioTempDir].
    }
  }

  File get _voiceAudioMigrationMarker =>
      File('${settingsStore.file.parent.path}/$voiceAudioMigrationMarkerName');

  /// Renames every pre-existing `voice-*.wav` to the kept prefix, once.
  ///
  /// Older builds left both kept recordings and abandoned ones under that
  /// name, and they cannot be told apart. The marker makes the pass
  /// idempotent so a later in-progress `voice-*.wav` is not renamed.
  /// Returns whether the marker is in place and the sweep may run.
  Future<bool> _preservePreExistingVoiceAudio() async {
    final marker = _voiceAudioMigrationMarker;
    try {
      if (await marker.exists()) return true;
    } catch (_) {
      return false;
    }

    try {
      if (await audioTempDir.exists()) {
        final pending = <File>[];
        await for (final entity in audioTempDir.list(followLinks: false)) {
          if (entity is! File) continue;
          if (_isLegacyVoiceCapture(_audioBaseName(entity.path))) {
            pending.add(entity);
          }
        }
        for (final file in pending) {
          final name = _audioBaseName(file.path);
          var dest = File('${file.parent.path}/$keptAudioFilePrefix$name');
          var suffix = 2;
          while (await dest.exists()) {
            if (suffix > 1000) {
              throw StateError('Could not rename a voice capture.');
            }
            dest = File(
              '${file.parent.path}/$keptAudioFilePrefix$suffix-$name',
            );
            suffix++;
          }
          await file.rename(dest.path);
        }
      }
      await marker.parent.create(recursive: true);
      await marker.writeAsString('1\n', flush: true);
      return true;
    } catch (_) {
      // Leave the marker unset so the next unlock retries. Skip the sweep
      // until then so an un-renamed capture is not deleted.
      return false;
    }
  }

  bool _isLegacyVoiceCapture(String name) =>
      name.startsWith('voice-') && name.endsWith('.wav');

  /// Deletes temporary voice files left behind by an abandoned capture.
  /// Recordings the user kept (name starts with [keptAudioFilePrefix]) stay.
  Future<void> _removeLeftoverAudio() async {
    try {
      if (!await audioTempDir.exists()) return;
      await for (final entity in audioTempDir.list(followLinks: false)) {
        if (entity is! File) continue;
        await _deleteUnkeptAudio(entity.path);
      }
    } catch (_) {
      // Unlock still proceeds. A file that could not be listed is retried
      // on the next unlock.
    }
  }

  Future<void> _deleteUnkeptAudio(String? path) async {
    if (path == null) return;
    final name = _audioBaseName(path);
    if (name.startsWith(keptAudioFilePrefix)) return;
    final file = File(path);
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // The file may still be open. The next unlock tries again.
    }
  }

  String _audioBaseName(String path) {
    final separator = path.lastIndexOf(RegExp(r'[/\\]'));
    return separator == -1 ? path : path.substring(separator + 1);
  }

  Future<void> changePassphrase(String current, String next) async {
    await vault.changePassphrase(current, next);
    await _refreshCachedDekAfterVaultHeaderChange();
  }

  Future<bool> enableBiometricUnlock() async {
    _setBusy(true);
    _biometricUnlockError = null;
    try {
      final availability = await biometricUnlockStore.checkAvailability();
      _biometricUnlockAvailability = availability;
      if (!availability.isAvailable) {
        _biometricUnlockError =
            availability.reason ?? 'Biometric unlock is not available.';
        notifyListeners();
        return false;
      }

      final binding = await _currentVaultBinding();
      if (binding == null || !vault.isUnlocked) {
        _biometricUnlockError =
            'Unlock with your passphrase before enabling biometric unlock.';
        notifyListeners();
        return false;
      }

      final dek = vault.exportDekForPlatformUnlockCache();
      try {
        await biometricUnlockStore.saveCachedDek(
          vaultBinding: binding,
          dek: dek,
        );
      } finally {
        _zero(dek);
      }

      _settings = _settings.copyWith(
        biometricUnlockEnabled: true,
        biometricUnlockVaultBinding: binding,
      );
      await settingsStore.save(_settings);
      _biometricUnlockReady = true;
      notifyListeners();
      return true;
    } catch (_) {
      _biometricUnlockError =
          'Biometric unlock could not be enabled on this device.';
      notifyListeners();
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> disableBiometricUnlock() =>
      _disableBiometricUnlock(saveSettings: true);

  Future<bool> unlockWithBiometric() async {
    _setBusy(true);
    _unlockError = null;
    _biometricUnlockError = null;
    try {
      final binding = await _currentVaultBinding();
      if (binding == null ||
          !_settings.biometricUnlockEnabled ||
          _settings.biometricUnlockVaultBinding != binding) {
        _unlockError = 'Biometric unlock needs to be set up again.';
        await _disableBiometricUnlock(saveSettings: true);
        notifyListeners();
        return false;
      }

      final cachedDek = await biometricUnlockStore.readCachedDek(
        vaultBinding: binding,
      );
      if (cachedDek == null) {
        _unlockError = 'Biometric unlock needs to be set up again.';
        await _disableBiometricUnlock(saveSettings: true);
        notifyListeners();
        return false;
      }

      try {
        await vault.unlockWithPlatformCachedDek(cachedDek);
        await repo.loadAll();
      } catch (_) {
        vault.lock();
        repo.clear();
        _unlockError =
            'Biometric unlock could not open this vault. Use your passphrase.';
        await _disableBiometricUnlock(saveSettings: true);
        notifyListeners();
        return false;
      } finally {
        _zero(cachedDek);
      }

      await _enterUnlocked();
      return true;
    } catch (_) {
      _unlockError = 'Biometric unlock failed. Use your passphrase.';
      notifyListeners();
      return false;
    } finally {
      _setBusy(false);
    }
  }

  // ---------------------------------------------------------------- notes ---

  Future<Note> newNote() async {
    final note = await repo.createNote();
    _selectedId = note.id;
    notifyListeners();
    return note;
  }

  /// Autosave entry point from the editor. No-op if nothing changed.
  Future<void> saveNote(
    String id, {
    required String title,
    required String body,
  }) async {
    final existing = repo.getNote(id);
    if (existing == null) return;
    if (existing.title == title && existing.body == body) return;
    await repo.updateNote(id, title: title, body: body);
    notifyListeners();
  }

  /// Soft-deletes a note into Recently Deleted (reversible via [restoreNote]).
  Future<void> deleteNote(String id) async {
    await repo.deleteNote(id);
    if (_selectedId == id) _selectedId = null;
    notifyListeners();
  }

  /// Restores a soft-deleted note back into the main list (the Undo action).
  Future<void> restoreNote(String id) async {
    await repo.restoreNote(id);
    notifyListeners();
  }

  /// Permanently removes a single soft-deleted note. Irreversible.
  Future<void> purgeNote(String id) async {
    await repo.purgeNote(id);
    if (_selectedId == id) _selectedId = null;
    notifyListeners();
  }

  /// Permanently removes every note in Recently Deleted. Irreversible.
  Future<void> emptyRecentlyDeleted() async {
    await repo.purgeAllDeleted();
    notifyListeners();
  }

  /// Toggles the pinned state of a note, moving it into or out of the pinned
  /// section at the top of the list. No-op if the note no longer exists.
  Future<void> togglePinned(String id) async {
    final note = repo.getNote(id);
    if (note == null) return;
    await repo.setPinned(id, !note.pinned);
    notifyListeners();
  }

  void selectNote(String? id) {
    _selectedId = id;
    notifyListeners();
  }

  void setSearch(String query) {
    _search = query;
    notifyListeners();
  }

  // ------------------------------------------------------------- settings ---

  Future<void> updateSettings(AppSettings next) async {
    final previous = _settings;
    _settings = next;
    // Reflect the change (theme, text size, auto-lock…) in the UI immediately,
    // then persist — the disk write must not gate the on-screen response.
    _resetAutoLock();
    notifyListeners();
    try {
      await settingsStore.save(next);
    } catch (_) {
      // The write failed, so on-disk state never changed — roll the in-memory
      // settings back so the UI can't keep showing a preference that was never
      // persisted, and let the caller surface the error.
      _settings = previous;
      _resetAutoLock();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> refreshBiometricUnlockState() => _refreshBiometricUnlockState();

  // --------------------------------------------------------------- export ---

  /// Default filenames for the "Save As" dialog (desktop) and for the private
  /// staging copy that gets shared (mobile). Timestamped so repeat exports
  /// don't collide.
  String suggestedBackupFileName() => 'notes-backup-${_stamp()}.notesbak';
  String suggestedNoteFileName() => 'note-${_stamp()}.notesbak';
  String suggestedPlaintextFolderName() => 'notes-plaintext-${_stamp()}';

  /// Writes the encrypted backup to [target]. When [target] is null (mobile),
  /// it is staged in the app's exports directory so the caller can hand it to
  /// the OS share sheet; on desktop the UI passes the user's chosen location.
  Future<File> exportEncryptedBackup({File? target}) async {
    final dest =
        target ?? File('${exportsDir.path}/${suggestedBackupFileName()}');
    return exporter.exportEncryptedBackup(dest);
  }

  /// Encrypted export of a single note, in the same format as a full backup
  /// (so it restores the same way and needs the same passphrase). See
  /// [exportEncryptedBackup] for how [target] is resolved.
  Future<File> exportEncryptedNote(String id, {File? target}) async {
    final dest =
        target ?? File('${exportsDir.path}/${suggestedNoteFileName()}');
    return exporter.exportEncryptedNote(dest, id);
  }

  /// Writes the plaintext (unencrypted) export as a folder of Markdown files.
  /// See [exportEncryptedBackup] for how [target] is resolved.
  Future<Directory> exportPlaintext({
    required bool confirmed,
    Directory? target,
  }) async {
    final dest =
        target ??
        Directory('${exportsDir.path}/${suggestedPlaintextFolderName()}');
    return exporter.exportPlaintext(dest, repo, confirmed: confirmed);
  }

  // --------------------------------------------------------------- import ---

  /// Restores an encrypted backup as this device's vault — the fresh-device
  /// path. Copies the backup's (already encrypted) header and note blobs to
  /// storage without decrypting anything, then leaves the app **locked** so the
  /// user unlocks with the backup's passphrase.
  ///
  /// Refuses to overwrite an existing vault unless [replaceExisting] is set;
  /// replacing is destructive, so the UI confirms first. Returns the number of
  /// notes restored. Propagates [VaultAlreadyExistsException] and
  /// [FormatException] for the UI to surface.
  Future<int> restoreFromBackup(
    File file, {
    bool replaceExisting = false,
  }) async {
    _setBusy(true);
    // The importer validates the whole backup *before* it deletes or writes
    // anything, so the pre-write failures below leave storage untouched and the
    // current session valid. Any other outcome — success, or a failure once
    // writing has begun — means storage no longer matches the live session, so
    // it must be reset.
    var storageMayHaveChanged = false;
    try {
      final json = await file.readAsString();
      try {
        final count = await importer.restoreAsNewVault(
          json,
          overwriteExisting: replaceExisting,
        );
        storageMayHaveChanged = true; // success: the vault was replaced
        return count;
      } on FormatException {
        rethrow; // invalid backup, rejected during validation — nothing written
      } on UnsupportedVaultException {
        rethrow; // unknown cipher, rejected during validation — nothing written
      } on VaultAlreadyExistsException {
        rethrow; // refused before any delete/write — nothing changed
      } catch (_) {
        storageMayHaveChanged = true; // failed mid-write — storage is uncertain
        rethrow;
      }
    } finally {
      // Drop the current session and cached biometric key, then set the phase
      // from what is actually on disk. A fail-closed restore that never wrote
      // its header leaves no vault, so we land back on the create/restore
      // screen rather than showing notes that are gone.
      if (storageMayHaveChanged) {
        // Dropping the in-memory session (zeroing the DEK, clearing notes) must
        // never be skipped. The disk-touching cleanup below can itself throw —
        // a full disk that failed the restore write will also fail the settings
        // write — so isolate it: a cleanup failure must not mask the original
        // restore error or strand the UI with `busy` stuck true.
        _autoLockTimer?.cancel();
        _autoLockTimer = null;
        repo.clear();
        vault.lock();
        _selectedId = null;
        _search = '';
        _unlockError = null;
        _biometricUnlockError = null;
        // Read the on-disk state first, in its own guard, so the phase always
        // reflects reality: a successful restore must report `locked` even if
        // the biometric cleanup below fails. Only a failure of the existence
        // check itself falls back to needsCreation.
        var exists = false;
        try {
          exists = await vault.vaultExists();
        } catch (_) {
          // Can't confirm what's on disk — fail closed to create/restore.
        }
        try {
          await _disableBiometricUnlock(saveSettings: true);
          await _refreshBiometricUnlockState(
            vaultExists: exists,
            notify: false,
          );
        } catch (_) {
          // Best-effort: the vault is already locked in memory.
          _biometricUnlockReady = false;
        }
        _phase = exists ? AppPhase.locked : AppPhase.needsCreation;
        notifyListeners();
      }
      _setBusy(false);
    }
  }

  /// Merges an encrypted backup's notes into the current, already-unlocked
  /// vault. Needs the passphrase the backup was made with. Each note is
  /// decrypted in memory and re-sealed under this vault's key with a fresh id,
  /// so nothing existing is overwritten. Returns the number of notes imported.
  ///
  /// Propagates [WrongPassphraseException] (nothing is imported),
  /// [DecryptionFailedException] (a tampered blob), and [FormatException] for
  /// the UI to surface.
  Future<int> importFromBackup(File file, String backupPassphrase) async {
    _setBusy(true);
    // A large import plus Argon2id (with the backup's own cost parameters) can
    // outlast the auto-lock interval. Locking mid-import would zero the DEK and
    // abort the persist loop partway, breaking the atomicity merge otherwise
    // guarantees. Two paths can lock: the auto-lock timer (suspended here, and
    // restarted in the finally) and lock-on-background (held off by the `busy`
    // guard in [onSentToBackground] while the import runs).
    _autoLockTimer?.cancel();
    _autoLockTimer = null;
    try {
      final json = await file.readAsString();
      final count = await importer.mergeIntoUnlockedVault(
        json,
        backupPassphrase: backupPassphrase,
        repository: repo,
      );
      notifyListeners(); // surface the newly imported notes
      return count;
    } finally {
      _resetAutoLock();
      _setBusy(false);
    }
  }

  // ------------------------------------------------------------ auto-lock ---

  void onUserActivity() {
    if (_phase == AppPhase.unlocked) _resetAutoLock();
  }

  void onSentToBackground() {
    // A running import or restore holds the DEK for its persist loop. Locking
    // here would abort it part-way and leave storage inconsistent, so defer.
    if (_busy) return;
    if (_phase == AppPhase.unlocked && _settings.lockOnBackground) lock();
  }

  void _resetAutoLock() {
    _autoLockTimer?.cancel();
    _autoLockTimer = null;
    if (_settings.autoLockMinutes <= 0 || _phase != AppPhase.unlocked) return;
    _autoLockTimer = Timer(Duration(minutes: _settings.autoLockMinutes), lock);
  }

  // ---------------------------------------------------------------- utils ---

  void _setBusy(bool value) {
    _busy = value;
    notifyListeners();
  }

  Future<void> _refreshBiometricUnlockState({
    bool notify = true,
    bool? vaultExists,
  }) async {
    _biometricUnlockAvailability = await biometricUnlockStore
        .checkAvailability();
    final exists = vaultExists ?? await vault.vaultExists();
    final binding = exists ? await _currentVaultBinding() : null;
    _biometricUnlockReady =
        _settings.biometricUnlockEnabled &&
        _biometricUnlockAvailability.isAvailable &&
        binding != null &&
        _settings.biometricUnlockVaultBinding == binding;
    if (notify) notifyListeners();
  }

  Future<void> _disableBiometricUnlock({required bool saveSettings}) async {
    await biometricUnlockStore.clearCachedDek();
    _settings = _settings.copyWith(
      biometricUnlockEnabled: false,
      biometricUnlockVaultBinding: null,
    );
    _biometricUnlockReady = false;
    if (saveSettings) await settingsStore.save(_settings);
    notifyListeners();
  }

  Future<void> _refreshCachedDekAfterVaultHeaderChange() async {
    if (!_settings.biometricUnlockEnabled) {
      await _refreshBiometricUnlockState();
      return;
    }

    final binding = await _currentVaultBinding();
    if (binding == null || !vault.isUnlocked) {
      await _disableBiometricUnlock(saveSettings: true);
      return;
    }

    final dek = vault.exportDekForPlatformUnlockCache();
    try {
      await biometricUnlockStore.saveCachedDek(vaultBinding: binding, dek: dek);
      _settings = _settings.copyWith(biometricUnlockVaultBinding: binding);
      await settingsStore.save(_settings);
      await _refreshBiometricUnlockState();
    } catch (_) {
      _biometricUnlockError =
          'Biometric unlock was disabled after the passphrase change.';
      await _disableBiometricUnlock(saveSettings: true);
    } finally {
      _zero(dek);
    }
  }

  Future<String?> _currentVaultBinding() async {
    if (!await vault.vaultExists()) return null;
    final meta = await store.readMetadata();
    return _vaultBinding(meta);
  }

  String _vaultBinding(VaultMetadata meta) {
    final kdf = meta.kdfParams;
    return [
      VaultMetadata.formatId,
      meta.version,
      meta.createdAt.toUtc().toIso8601String(),
      meta.cipher.id,
      kdf.memoryKiB,
      kdf.iterations,
      kdf.parallelism,
      base64UrlEncode(kdf.salt),
      base64UrlEncode(meta.wrappedKey),
    ].join('|');
  }

  void _zero(Uint8List bytes) => zeroBytes(bytes);

  String _stamp() =>
      DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');

  @override
  void dispose() {
    _autoLockTimer?.cancel();
    final transcription = this.transcription;
    if (transcription is DisposableTranscriptionService) {
      (transcription as DisposableTranscriptionService).dispose();
    }
    super.dispose();
  }
}
