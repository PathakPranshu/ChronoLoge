import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../authentication/shared/providers/auth_provider.dart';
import '../../../authentication/shared/providers/secure_storage_provider.dart';
import '../../data/models/diary_view_models.dart';
import '../../data/repositories/diary_view_repository.dart';

class DiaryViewState {
  const DiaryViewState({
    this.date = '',
    this.entry,
    this.isLoading = true,
    this.isBusy = false,
    this.notFound = false,
    this.errorMessage,
  });

  final String date;
  final DiaryViewEntry? entry;
  final bool isLoading;
  final bool isBusy;
  final bool notFound;
  final String? errorMessage;

  DiaryViewState copyWith({
    String? date,
    DiaryViewEntry? entry,
    bool? isLoading,
    bool? isBusy,
    bool? notFound,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DiaryViewState(
      date: date ?? this.date,
      entry: entry ?? this.entry,
      isLoading: isLoading ?? this.isLoading,
      isBusy: isBusy ?? this.isBusy,
      notFound: notFound ?? this.notFound,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final diaryViewViewModelProvider =
    NotifierProvider.autoDispose<DiaryViewViewModel, DiaryViewState>(
      DiaryViewViewModel.new,
    );

class DiaryViewViewModel extends Notifier<DiaryViewState> {
  bool _disposed = false;

  @override
  DiaryViewState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    return const DiaryViewState();
  }

  Future<void> load(String date) async {
    state = state.copyWith(
      date: date,
      isLoading: true,
      notFound: false,
      clearError: true,
    );

    try {
      final entry =
          await ref.read(diaryViewRepositoryProvider).loadDiaryEntry(date);
      if (_disposed) return;

      if (entry == null) {
        state = state.copyWith(isLoading: false, notFound: true);
        return;
      }

      state = state.copyWith(
        entry: entry,
        isLoading: false,
        notFound: false,
        clearError: true,
      );
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not load this diary entry. Please try again.',
      );
    }
  }

  Future<void> refresh() async {
    if (state.date.isEmpty) return;
    await load(state.date);
  }

  Future<void> toggleFavorite() async {
    final current = state.entry;
    if (current == null || state.isBusy) return;

    final nextFavorite = !current.isFavorite;
    state = state.copyWith(
      entry: current.copyWith(isFavorite: nextFavorite),
      clearError: true,
    );

    try {
      await ref
          .read(diaryViewRepositoryProvider)
          .setFavorite(current.date, nextFavorite);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        entry: current,
        errorMessage: 'Could not update favorite status.',
      );
    }
  }

  /// Moves the diary entry to the Recycle Bin. If biometrics are enabled in
  /// Settings and supported on the device, verifies identity before deleting.
  Future<bool> softDeleteDiary() async {
    final current = state.entry;
    if (current == null || state.isBusy) return false;

    state = state.copyWith(isBusy: true, clearError: true);

    try {
      final biometricEnabled =
          await ref.read(secureStorageProvider).getBiometricPreference();
      if (_disposed) return false;

      if (biometricEnabled) {
        final authRepo = ref.read(authRepositoryProvider);
        if (await authRepo.canUseBiometrics()) {
          final verified = await authRepo.authenticateWithBiometrics(
            'Verify your identity to move this diary to Recycle Bin',
            'Confirm Deletion',
            'Cancel',
          );
          if (_disposed) return false;

          if (!verified) {
            state = state.copyWith(
              isBusy: false,
              errorMessage: 'Biometric verification cancelled.',
            );
            return false;
          }
        }
      }

      await ref.read(diaryViewRepositoryProvider).softDeleteEntry(current.date);
      if (_disposed) return false;

      state = state.copyWith(isBusy: false);
      return true;
    } catch (_) {
      if (_disposed) return false;
      state = state.copyWith(
        isBusy: false,
        errorMessage: 'Could not delete this diary. Please try again.',
      );
      return false;
    }
  }
}