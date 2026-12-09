import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { CreateDraftTab } from '../CreateDraftTab';
import apiClient from '../../../service/api';
import { toast } from 'sonner';

vi.mock('../../../service/api', () => ({
  default: {
    get: vi.fn(),
    post: vi.fn(),
    put: vi.fn(),
    delete: vi.fn(),
  },
}));

vi.mock('sonner', () => ({
  toast: {
    success: vi.fn(),
    error: vi.fn(),
  },
}));

function renderCreateDraftTab(onClose = vi.fn()) {
  const queryClient = new QueryClient({
    defaultOptions: {
      queries: { retry: false },
      mutations: { retry: false },
    },
  });
  return {
    onClose,
    ...render(
      <QueryClientProvider client={queryClient}>
        <CreateDraftTab onClose={onClose} />
      </QueryClientProvider>
    ),
  };
}

describe('CreateDraftTab — Smart Duplicate Check', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('does NOT fire duplicate-check API calls on keystrokes while typing', async () => {
    renderCreateDraftTab();
    const user = userEvent.setup();

    await user.type(screen.getByLabelText(/runbook title/i), 'Redis Cache Eviction Mitigation');
    await user.type(
      screen.getByLabelText(/markdown content/i),
      'Inspect INFO memory and maxmemory-policy on session-cache cluster.'
    );

    await new Promise((r) => setTimeout(r, 150));
    expect(apiClient.post).not.toHaveBeenCalled();
  });

  it('checks once on Save Draft (zero-LLM default), shows Draft badge, and merges into existing draft', async () => {
    vi.mocked(apiClient.post)
      .mockResolvedValueOnce({
        data: {
          has_duplicates: true,
          threshold: 0.35,
          suggestion: 'Similar draft exists',
          matches: [
            {
              id: 'draft-2',
              name: 'Redis Cache Eviction Surge - Response Runbook',
              source_type: 'ai_generated',
              is_draft: true,
              similarity_score: 0.81,
              content_size_bytes: 320,
              updated_at: '2026-01-15T00:00:00Z',
              content_preview: 'Inspect INFO memory',
              content: '# Redis Cache Eviction\nExisting steps.',
              matched_reasons: ['Title keywords overlap: redis, cache, eviction'],
            },
          ],
        },
      })
      .mockResolvedValueOnce({
        data: { id: 'draft-2', name: 'Redis Cache Eviction Surge - Response Runbook' },
      });

    const { onClose } = renderCreateDraftTab();
    const user = userEvent.setup();

    await user.type(screen.getByLabelText(/runbook title/i), 'Redis Cache Eviction Mitigation');
    await user.type(screen.getByLabelText(/markdown content/i), 'Check redis-cli --bigkeys.');
    await user.click(screen.getByRole('button', { name: /save draft/i }));

    await waitFor(() => {
      expect(apiClient.post).toHaveBeenCalledWith('/runbooks/check-duplicate', {
        title: 'Redis Cache Eviction Mitigation',
        content: 'Check redis-cli --bigkeys.',
        include_drafts: true,
        use_semantic: false,
      });
    });

    // Dialog opens with Draft badge and Update Existing Draft button
    expect(await screen.findByText(/similar draft runbook already exists/i)).toBeInTheDocument();
    expect(screen.getByText('Draft')).toBeInTheDocument();

    await user.click(screen.getByRole('button', { name: /update existing draft/i }));

    await waitFor(() => {
      expect(apiClient.post).toHaveBeenCalledWith('/runbooks/new/merge', {
        target_runbook_id: 'draft-2',
        mode: 'append',
        title: undefined,
        content: 'Check redis-cli --bigkeys.',
      });
    });
    expect(toast.success).toHaveBeenCalled();
    expect(onClose).toHaveBeenCalled();
  });

  it('allows saving as a new draft anyway with force_create=true', async () => {
    vi.mocked(apiClient.post)
      .mockResolvedValueOnce({
        data: {
          has_duplicates: true,
          threshold: 0.35,
          suggestion: 'Similar runbook exists',
          matches: [
            {
              id: 'rb-1',
              name: 'DLQ Alert Triage Runbook',
              source_type: 'file',
              is_draft: false,
              similarity_score: 0.74,
              content_size_bytes: 500,
              updated_at: '2026-01-15T00:00:00Z',
              content_preview: 'DLQ steps',
              content: '# DLQ Alert Triage',
              matched_reasons: ['Title keywords overlap: dlq'],
            },
          ],
        },
      })
      .mockResolvedValueOnce({
        data: { id: 'draft-9', name: 'Kafka DLQ Custom Draft' },
      });

    const { onClose } = renderCreateDraftTab();
    const user = userEvent.setup();

    await user.type(screen.getByLabelText(/runbook title/i), 'Kafka DLQ Custom Draft');
    await user.type(screen.getByLabelText(/markdown content/i), 'Custom DLQ replay procedure.');
    await user.click(screen.getByRole('button', { name: /save draft/i }));

    expect(await screen.findByText(/similar runbook already exists/i)).toBeInTheDocument();
    expect(screen.getByText('Published')).toBeInTheDocument();

    await user.click(screen.getByRole('button', { name: /save as new draft anyway/i }));

    await waitFor(() => {
      expect(apiClient.post).toHaveBeenCalledWith('/runbooks/drafts', {
        title: 'Kafka DLQ Custom Draft',
        content: 'Custom DLQ replay procedure.',
        force_create: true,
      });
    });
    expect(onClose).toHaveBeenCalled();
  });

  it('saves directly without opening duplicate dialog when no similar runbooks exist', async () => {
    vi.mocked(apiClient.post)
      .mockResolvedValueOnce({
        data: {
          has_duplicates: false,
          threshold: 0.35,
          suggestion: null,
          matches: [],
        },
      })
      .mockResolvedValueOnce({
        data: { id: 'draft-3', name: 'TLS Certificate Rotation' },
      });

    const { onClose } = renderCreateDraftTab();
    const user = userEvent.setup();

    await user.type(screen.getByLabelText(/runbook title/i), 'TLS Certificate Rotation');
    await user.type(screen.getByLabelText(/markdown content/i), 'Renew ingress certificates via cert-manager.');
    await user.click(screen.getByRole('button', { name: /save draft/i }));

    await waitFor(() => {
      expect(apiClient.post).toHaveBeenCalledWith('/runbooks/drafts', {
        title: 'TLS Certificate Rotation',
        content: 'Renew ingress certificates via cert-manager.',
        force_create: false,
      });
    });
    expect(onClose).toHaveBeenCalled();
  });

  it('supports explicit on-demand Check Similar button without saving', async () => {
    vi.mocked(apiClient.post).mockResolvedValueOnce({
      data: {
        has_duplicates: false,
        threshold: 0.35,
        suggestion: null,
        matches: [],
      },
    });

    renderCreateDraftTab();
    const user = userEvent.setup();

    await user.type(screen.getByLabelText(/runbook title/i), 'Unique Incident Guide');
    await user.click(screen.getByRole('button', { name: /check similar/i }));

    await waitFor(() => {
      expect(apiClient.post).toHaveBeenCalledTimes(1);
    });
    expect(apiClient.post).toHaveBeenCalledWith('/runbooks/check-duplicate', {
      title: 'Unique Incident Guide',
      content: '',
      include_drafts: true,
      use_semantic: false,
    });
    expect(
      await screen.findByText(/no similar runbooks or drafts found/i)
    ).toBeInTheDocument();
  });
});
