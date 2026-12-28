import {
  Component,
  useCallback,
  useEffect,
  useRef,
  useState,
  type ErrorInfo,
  type ReactNode,
} from 'react';
import { Pressable, StyleSheet, Text, useColorScheme, View } from 'react-native';
import { SafeAreaProvider, useSafeAreaInsets } from 'react-native-safe-area-context';
import { StatusBar } from 'expo-status-bar';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import type {
  BootstrapProgress,
  DatasetStatus,
  TransitFeedProvider,
  TransitRepository,
} from './src/types/transit';
import { getThemeTokens, type ThemeTokens } from './src/theme/tokens';
import {
  bootstrapOfflineAssets,
  readBootstrapMarker,
  type BootstrapMarker,
  type BootstrapResult,
} from './src/data/asset-bootstrap';
import {
  buildDatasetStatus,
  openExpoTransitRepository,
} from './src/data/transit-db';
import { ScheduleEstimatorProvider } from './src/feed/schedule-estimator';
import { BootstrapScreen } from './src/components/BootstrapScreen';
import { MainMapScreen } from './src/screens/MainMapScreen';

interface ErrorBoundaryProps {
  readonly theme: ThemeTokens;
  readonly children: ReactNode;
}

interface ErrorBoundaryState {
  readonly hasError: boolean;
  readonly message: string;
}

interface ErrorFallbackProps {
  readonly theme: ThemeTokens;
  readonly message: string;
  readonly onReset: () => void;
}

function ErrorFallbackView({ theme, message, onReset }: ErrorFallbackProps) {
  const insets = useSafeAreaInsets();
  return (
    <View
      style={[
        styles.errorRoot,
        {
          backgroundColor: theme.colors.background,
          paddingTop: insets.top + theme.spacing.xl,
          paddingBottom: insets.bottom + theme.spacing.xl,
          paddingHorizontal: theme.spacing.xl,
        },
      ]}
    >
      <View
        style={[
          styles.errorCard,
          {
            backgroundColor: theme.colors.surface,
            borderColor: theme.colors.danger,
            borderRadius: theme.radius.lg,
            padding: theme.spacing.xl,
            gap: theme.spacing.md,
          },
        ]}
      >
        <MaterialCommunityIcons
          name="alert-octagon-outline"
          size={36}
          color={theme.colors.danger}
          importantForAccessibility="no"
        />
        <Text style={[theme.typography.heading, { color: theme.colors.textPrimary }]}>
          Terjadi kesalahan tak terduga
        </Text>
        <Text style={[theme.typography.body, { color: theme.colors.textSecondary }]}>
          {message}
        </Text>
        <Pressable
          onPress={onReset}
          accessibilityRole="button"
          accessibilityLabel="Muat ulang aplikasi TransumMap"
          android_ripple={{ color: theme.colors.scrim }}
          style={({ pressed }) => [
            styles.resetButton,
            {
              minHeight: theme.touchTarget.minSize,
              borderRadius: theme.radius.md,
              backgroundColor: theme.colors.primary,
              opacity: pressed ? 0.85 : 1,
            },
          ]}
        >
          <MaterialCommunityIcons
            name="refresh"
            size={theme.iconSize.md}
            color={theme.colors.onPrimary}
            importantForAccessibility="no"
          />
          <Text style={[theme.typography.title, { color: theme.colors.onPrimary }]}>
            Muat Ulang Aplikasi
          </Text>
        </Pressable>
      </View>
    </View>
  );
}

class AppErrorBoundary extends Component<ErrorBoundaryProps, ErrorBoundaryState> {
  override state: ErrorBoundaryState = {
    hasError: false,
    message: '',
  };

  static getDerivedStateFromError(error: Error): ErrorBoundaryState {
    return {
      hasError: true,
      message: error.message || 'Komponen aplikasi gagal ditampilkan.',
    };
  }

  override componentDidCatch(_error: Error, _info: ErrorInfo): void {
    // Error sudah ditangkap ke state fallback agar aplikasi tidak keluar mendadak.
  }

  private readonly handleReset = (): void => {
    this.setState({ hasError: false, message: '' });
  };

  override render(): ReactNode {
    if (this.state.hasError) {
      return (
        <ErrorFallbackView
          theme={this.props.theme}
          message={this.state.message}
          onReset={this.handleReset}
        />
      );
    }
    return this.props.children;
  }
}

interface ReadySession {
  readonly repo: TransitRepository;
  readonly feedProvider: TransitFeedProvider;
  readonly bootstrapResult: BootstrapResult;
  readonly initialStatus: DatasetStatus;
  readonly initialMarker: BootstrapMarker | null;
}

const INITIAL_PROGRESS: BootstrapProgress = {
  stage: 'checking',
  progress: 0.05,
  message: 'Memeriksa ketersediaan data peta dan jadwal lokal...',
};

function TransumMapRoot() {
  const systemScheme = useColorScheme();
  const theme = getThemeTokens(systemScheme === 'dark' ? 'dark' : 'light');

  const [progress, setProgress] = useState<BootstrapProgress>(INITIAL_PROGRESS);
  const [bootstrapError, setBootstrapError] = useState<string | null>(null);
  const [session, setSession] = useState<ReadySession | null>(null);

  const activeRepoRef = useRef<TransitRepository | null>(null);
  const bootstrapResultRef = useRef<BootstrapResult | null>(null);
  const mountedRef = useRef<boolean>(true);

  const runBootstrap = useCallback(async () => {
    setBootstrapError(null);
    setProgress(INITIAL_PROGRESS);

    try {
      const result = await bootstrapOfflineAssets({
        onProgress: (nextProgress) => {
          if (mountedRef.current) {
            setProgress(nextProgress);
          }
        },
      });
      if (!mountedRef.current) {
        return;
      }
      bootstrapResultRef.current = result;

      setProgress({
        stage: 'verifying',
        progress: 0.94,
        message: 'Membuka database jadwal offline...',
      });

      const repo = await openExpoTransitRepository(
        result.sqliteFilename,
        result.sqliteDirectory,
      );
      if (!mountedRef.current) {
        await repo.close().catch(() => undefined);
        return;
      }
      activeRepoRef.current = repo;

      const marker = await readBootstrapMarker();
      const status = await buildDatasetStatus(repo, {
        sqlitePath: result.sqlitePath,
        pmtilesUri: result.pmtilesUri,
        pmtilesVersion: marker?.pmtilesVersion ?? null,
      });
      if (!mountedRef.current) {
        return;
      }

      const feedProvider = new ScheduleEstimatorProvider(repo);

      setProgress({
        stage: 'ready',
        progress: 1,
        message: 'Data peta dan jadwal offline siap digunakan.',
      });

      setSession({
        repo,
        feedProvider,
        bootstrapResult: result,
        initialStatus: status,
        initialMarker: marker,
      });
    } catch (error) {
      if (!mountedRef.current) {
        return;
      }
      const message =
        error instanceof Error
          ? error.message
          : 'Gagal menyiapkan data offline. Pastikan ruang penyimpanan cukup.';
      setBootstrapError(message);
    }
  }, []);

  useEffect(() => {
    mountedRef.current = true;
    void runBootstrap();
    return () => {
      mountedRef.current = false;
      const currentRepo = activeRepoRef.current;
      activeRepoRef.current = null;
      if (currentRepo) {
        void currentRepo.close().catch(() => undefined);
      }
    };
  }, [runBootstrap]);

  const handleBeforeSqliteSwap = useCallback(async () => {
    const currentRepo = activeRepoRef.current;
    activeRepoRef.current = null;
    if (currentRepo) {
      await currentRepo.close();
    }
  }, []);

  const handleAfterSqliteSwap = useCallback(async (): Promise<TransitRepository> => {
    const result = bootstrapResultRef.current;
    if (!result) {
      throw new Error('Lokasi aset SQLite belum tersedia.');
    }
    const reopened = await openExpoTransitRepository(
      result.sqliteFilename,
      result.sqliteDirectory,
    );
    activeRepoRef.current = reopened;
    const nextFeedProvider = new ScheduleEstimatorProvider(reopened);
    const nextMarker = await readBootstrapMarker();
    const nextStatus = await buildDatasetStatus(reopened, {
      sqlitePath: result.sqlitePath,
      pmtilesUri: result.pmtilesUri,
      pmtilesVersion: nextMarker?.pmtilesVersion ?? null,
      lastCheckedAtMs: Date.now(),
    });

    setSession({
      repo: reopened,
      feedProvider: nextFeedProvider,
      bootstrapResult: result,
      initialStatus: nextStatus,
      initialMarker: nextMarker,
    });
    return reopened;
  }, []);

  return (
    <AppErrorBoundary theme={theme}>
      <StatusBar style={theme.isDark ? 'light' : 'dark'} />
      {session ? (
        <MainMapScreen
          repo={session.repo}
          feedProvider={session.feedProvider}
          bootstrapResult={session.bootstrapResult}
          initialStatus={session.initialStatus}
          initialMarker={session.initialMarker}
          theme={theme}
          onBeforeSqliteSwap={handleBeforeSqliteSwap}
          onAfterSqliteSwap={handleAfterSqliteSwap}
        />
      ) : (
        <BootstrapScreen
          progress={progress}
          errorMessage={bootstrapError}
          onRetry={runBootstrap}
          theme={theme}
        />
      )}
    </AppErrorBoundary>
  );
}

export default function App() {
  return (
    <SafeAreaProvider>
      <TransumMapRoot />
    </SafeAreaProvider>
  );
}

const styles = StyleSheet.create({
  errorRoot: {
    flex: 1,
    justifyContent: 'center',
  },
  errorCard: {
    borderWidth: 1,
    maxWidth: 440,
    width: '100%',
    alignSelf: 'center',
  },
  resetButton: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
    paddingHorizontal: 16,
  },
});
