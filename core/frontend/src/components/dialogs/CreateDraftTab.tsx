import { useState } from 'react';
import { Button } from '../ui/button';
import { Input } from '../ui/input';
import { Label } from '../ui/label';
import { Textarea } from '../ui/textarea';
import { DialogFooter } from '../ui/dialog';
import { AlertTriangle, CheckCircle2, Loader2, Search, Sparkles } from 'lucide-react';
import {
  useCheckDuplicateRunbook,
  useCreateRunbookDraft,
  useMergeRunbookDraft,
} from '../../hooks/useRunbooks';
import { SimilarRunbookMatch } from '../../types/runbooks';
import { DuplicateRunbookDialog } from './DuplicateRunbookDialog';
import { toast } from 'sonner';

interface CreateDraftTabProps {
  onClose: () => void;
}

export function CreateDraftTab({ onClose }: CreateDraftTabProps) {
  const [title, setTitle] = useState('');
  const [content, setContent] = useState('');
  const [checkedMatches, setCheckedMatches] = useState<SimilarRunbookMatch[] | null>(null);
  const [duplicateDialogMatches, setDuplicateDialogMatches] = useState<SimilarRunbookMatch[]>([]);
  const [isDuplicateDialogOpen, setIsDuplicateDialogOpen] = useState(false);

  const checkDuplicateMutation = useCheckDuplicateRunbook();
  const createDraftMutation = useCreateRunbookDraft();
  const mergeDraftMutation = useMergeRunbookDraft();

  function handleTitleChange(value: string) {
    setTitle(value);
    if (checkedMatches !== null) {
      setCheckedMatches(null);
    }
  }

  function handleContentChange(value: string) {
    setContent(value);
    if (checkedMatches !== null) {
      setCheckedMatches(null);
    }
  }

  // Explicit on-demand check (no chatty keystroke requests)
  async function handleManualDuplicateCheck() {
    const cleanTitle = title.trim();
    const cleanContent = content.trim();
    if (!cleanTitle && !cleanContent) return;

    try {
      const checkResult = await checkDuplicateMutation.mutateAsync({
        title: cleanTitle,
        content: cleanContent,
        include_drafts: true,
        use_semantic: false,
      });
      setCheckedMatches(checkResult.matches || []);
    } catch (error) {
      console.error('Failed to check for similar runbooks:', error);
      toast.error('Could not check for similar runbooks right now.');
    }
  }

  async function handleSaveDraft(e: React.FormEvent) {
    e.preventDefault();
    const cleanTitle = title.trim();
    const cleanContent = content.trim();
    if (!cleanTitle || !cleanContent) return;

    try {
      // Single zero-LLM duplicate check right before saving a new draft runbook
      const checkResult = await checkDuplicateMutation.mutateAsync({
        title: cleanTitle,
        content: cleanContent,
        include_drafts: true,
        use_semantic: false,
      });

      setCheckedMatches(checkResult.matches || []);

      if (checkResult.has_duplicates && checkResult.matches.length > 0) {
        setDuplicateDialogMatches(checkResult.matches);
        setIsDuplicateDialogOpen(true);
        return;
      }

      await createDraftMutation.mutateAsync({
        title: cleanTitle,
        content: cleanContent,
        force_create: false,
      });
      toast.success(`Draft runbook "${cleanTitle}" saved for review`);
      onClose();
    } catch (error: any) {
      // Handle 409 conflict with duplicate_check payload if server caught a duplicate
      const serverDuplicate = error?.response?.data?.detail?.duplicate_check;
      if (error?.response?.status === 409 && serverDuplicate?.matches?.length) {
        setCheckedMatches(serverDuplicate.matches);
        setDuplicateDialogMatches(serverDuplicate.matches);
        setIsDuplicateDialogOpen(true);
        return;
      }
      console.error('Failed to save draft runbook:', error);
      toast.error('Failed to save draft runbook. Please try again.');
    }
  }

  async function handleUpdateExisting(target: SimilarRunbookMatch, mode: 'append' | 'replace') {
    try {
      await mergeDraftMutation.mutateAsync({
        target_runbook_id: target.id,
        mode,
        content: content.trim(),
      });
      const targetLabel = target.is_draft ? 'draft' : 'runbook';
      toast.success(
        `Updated existing ${targetLabel} "${target.name}" (${mode === 'append' ? 'appended draft' : 'replaced content'})`
      );
      setIsDuplicateDialogOpen(false);
      onClose();
    } catch (error) {
      console.error('Failed to update existing runbook:', error);
      toast.error(`Failed to update "${target.name}". Please try again.`);
    }
  }

  async function handleCreateNewAnyway() {
    try {
      await createDraftMutation.mutateAsync({
        title: title.trim(),
        content: content.trim(),
        force_create: true,
      });
      toast.success(`Saved "${title.trim()}" as a new draft runbook`);
      setIsDuplicateDialogOpen(false);
      onClose();
    } catch (error) {
      console.error('Failed to force-create draft runbook:', error);
      toast.error('Failed to save draft runbook. Please try again.');
    }
  }

  const isBusy =
    checkDuplicateMutation.isPending ||
    createDraftMutation.isPending ||
    mergeDraftMutation.isPending;

  const canCheck = (title.trim().length > 0 || content.trim().length > 0) && !isBusy;
  const canSubmit = title.trim().length > 0 && content.trim().length > 0 && !isBusy;

  return (
    <>
      <form onSubmit={handleSaveDraft} className="space-y-4">
        <p className="text-sm text-muted-foreground">
          Draft a new Markdown runbook. Before saving, CloudMax checks existing runbooks and pending drafts for similar procedures and suggests updating an existing one if there is overlap.
        </p>

        <div className="space-y-2">
          <Label htmlFor="draft-runbook-title">Runbook Title</Label>
          <Input
            id="draft-runbook-title"
            value={title}
            onChange={(e) => handleTitleChange(e.target.value)}
            placeholder="e.g. Kafka Booking DLQ Spike Triage"
            required
          />
        </div>

        <div className="space-y-2">
          <Label htmlFor="draft-runbook-content">Markdown Content</Label>
          <Textarea
            id="draft-runbook-content"
            value={content}
            onChange={(e) => handleContentChange(e.target.value)}
            placeholder={'# Overview\nDescribe trigger conditions, investigation steps, and remediation...\n\n## Steps\n1. Check service metrics and logs\n2. Mitigate root cause'}
            className="min-h-[180px] font-mono text-sm"
            required
          />
        </div>

        {/* On-demand / pre-save duplicate check status */}
        {checkedMatches && checkedMatches.length > 0 ? (
          <div className="rounded-md border border-amber-300 bg-amber-50 p-3 text-sm">
            <div className="flex items-start justify-between gap-2">
              <div className="flex items-start gap-2">
                <AlertTriangle className="h-4 w-4 text-amber-700 mt-0.5 flex-shrink-0" />
                <div className="space-y-0.5">
                  <p className="font-medium text-amber-950">
                    Similar {checkedMatches[0].is_draft ? 'draft' : 'runbook'} detected: "{checkedMatches[0].name}" ({Math.round(checkedMatches[0].similarity_score * 100)}% match)
                  </p>
                  <p className="text-xs text-amber-800">
                    Consider updating this existing {checkedMatches[0].is_draft ? 'pending draft' : 'runbook'} instead of creating a duplicate.
                  </p>
                </div>
              </div>
              <Button
                type="button"
                variant="outline"
                size="sm"
                className="h-7 text-xs border-amber-400 bg-white text-amber-900 hover:bg-amber-100 flex-shrink-0"
                onClick={() => {
                  setDuplicateDialogMatches(checkedMatches);
                  setIsDuplicateDialogOpen(true);
                }}
              >
                Review & Update
              </Button>
            </div>
          </div>
        ) : checkedMatches && checkedMatches.length === 0 ? (
          <div className="flex items-center gap-2 rounded-md border border-emerald-200 bg-emerald-50/70 px-3 py-2 text-xs text-emerald-800">
            <CheckCircle2 className="h-4 w-4 text-emerald-600 flex-shrink-0" />
            <span>No similar runbooks or drafts found — ready to save as a new draft.</span>
          </div>
        ) : (
          <div className="flex items-center justify-between gap-2 text-xs text-muted-foreground">
            <div className="flex items-center gap-2">
              <Sparkles className="h-3.5 w-3.5 text-primary" />
              <span>Duplicate check runs automatically when you save (no background API calls while typing).</span>
            </div>
            <Button
              type="button"
              variant="ghost"
              size="sm"
              disabled={!canCheck}
              onClick={handleManualDuplicateCheck}
              className="h-7 gap-1.5 text-xs text-primary flex-shrink-0"
            >
              {checkDuplicateMutation.isPending ? (
                <Loader2 className="h-3.5 w-3.5 animate-spin" />
              ) : (
                <Search className="h-3.5 w-3.5" />
              )}
              Check Similar
            </Button>
          </div>
        )}

        <DialogFooter className="pt-2">
          <Button type="button" variant="outline" onClick={onClose}>
            Cancel
          </Button>
          <Button
            type="submit"
            disabled={!canSubmit}
            className="active-range-bg text-white gap-2"
          >
            {checkDuplicateMutation.isPending || createDraftMutation.isPending ? (
              <>
                <Loader2 className="h-4 w-4 animate-spin" />
                Checking & Saving...
              </>
            ) : (
              'Save Draft'
            )}
          </Button>
        </DialogFooter>
      </form>

      <DuplicateRunbookDialog
        open={isDuplicateDialogOpen}
        onOpenChange={setIsDuplicateDialogOpen}
        draftTitle={title.trim()}
        draftContent={content.trim()}
        matches={duplicateDialogMatches}
        isUpdating={mergeDraftMutation.isPending}
        isCreating={createDraftMutation.isPending}
        createLabel="Save as New Draft Anyway"
        onUpdateExisting={handleUpdateExisting}
        onCreateNewAnyway={handleCreateNewAnyway}
      />
    </>
  );
}
