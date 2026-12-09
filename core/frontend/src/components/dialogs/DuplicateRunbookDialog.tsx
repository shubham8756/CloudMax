import { useState, useEffect } from 'react';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '../ui/dialog';
import { Button } from '../ui/button';
import { Badge } from '../ui/badge';
import { RadioGroup, RadioGroupItem } from '../ui/radio-group';
import { Label } from '../ui/label';
import {
  AlertTriangle,
  FileText,
  GitMerge,
  Loader2,
  PlusCircle,
  Columns2,
  Clock,
} from 'lucide-react';
import { SimilarRunbookMatch } from '../../types/runbooks';
import { formatFileSize } from '../../hooks/useRunbooks';

interface DuplicateRunbookDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  draftTitle: string;
  draftContent: string;
  matches: SimilarRunbookMatch[];
  isUpdating?: boolean;
  isCreating?: boolean;
  createLabel?: string;
  onUpdateExisting: (target: SimilarRunbookMatch, mode: 'append' | 'replace') => Promise<void> | void;
  onCreateNewAnyway: () => Promise<void> | void;
}

const formatSourceLabel = (source: string) => {
  const map: Record<string, string> = {
    file: 'File',
    confluence: 'Confluence',
    ai_generated: 'AI-generated',
  };
  return map[source] || source;
};

const formatRelativeDate = (iso: string) => {
  try {
    return new Date(iso).toLocaleDateString('en-US', {
      month: 'short',
      day: 'numeric',
      year: 'numeric',
    });
  } catch {
    return iso;
  }
};

export function DuplicateRunbookDialog({
  open,
  onOpenChange,
  draftTitle,
  draftContent,
  matches,
  isUpdating = false,
  isCreating = false,
  createLabel = 'Save as New Draft Anyway',
  onUpdateExisting,
  onCreateNewAnyway,
}: DuplicateRunbookDialogProps) {
  const [selectedMatchId, setSelectedMatchId] = useState<string>(matches[0]?.id || '');
  const [mergeMode, setMergeMode] = useState<'append' | 'replace'>('append');
  const [showCompare, setShowCompare] = useState(false);

  useEffect(() => {
    if (open && matches.length > 0) {
      setSelectedMatchId(matches[0].id);
      setMergeMode('append');
      setShowCompare(false);
    }
  }, [open, matches]);

  const selectedMatch = matches.find((m) => m.id === selectedMatchId) || matches[0];
  const isBusy = isUpdating || isCreating;

  if (!selectedMatch) {
    return null;
  }

  return (
    <Dialog open={open} onOpenChange={(nextOpen) => !isBusy && onOpenChange(nextOpen)}>
      <DialogContent className="sm:max-w-2xl max-h-[88vh] flex flex-col">
        <DialogHeader>
          <div className="flex items-start gap-3">
            <div className="mt-0.5 rounded-full bg-amber-100 p-2 text-amber-700">
              <AlertTriangle className="h-5 w-5" />
            </div>
            <div className="space-y-1">
              <DialogTitle className="text-lg font-semibold text-foreground">
                {selectedMatch.is_draft ? 'Similar Draft Runbook Already Exists' : 'Similar Runbook Already Exists'}
              </DialogTitle>
              <DialogDescription className="text-sm text-muted-foreground">
                Before saving <span className="font-medium text-foreground">"{draftTitle}"</span>, we found{' '}
                {matches.length === 1
                  ? selectedMatch.is_draft
                    ? 'an existing pending draft'
                    : 'an existing runbook'
                  : `${matches.length} existing runbooks or drafts`}{' '}
                covering similar procedures. Updating it keeps incident triage guidance consolidated.
              </DialogDescription>
            </div>
          </div>
        </DialogHeader>

        <div className="flex-1 overflow-y-auto space-y-4 py-2 pr-1">
          {/* Matched runbooks list */}
          <div className="space-y-2">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
                Suggested Runbook{matches.length > 1 ? 's' : ''} to Update
              </span>
              <Button
                type="button"
                variant="ghost"
                size="sm"
                onClick={() => setShowCompare((prev) => !prev)}
                className="h-7 gap-1.5 text-xs text-primary"
              >
                <Columns2 className="h-3.5 w-3.5" />
                {showCompare ? 'Hide comparison' : 'Compare content'}
              </Button>
            </div>

            <div className="space-y-2">
              {matches.map((match) => {
                const isSelected = match.id === selectedMatch.id;
                const percent = Math.round(match.similarity_score * 100);
                return (
                  <button
                    key={match.id}
                    type="button"
                    onClick={() => setSelectedMatchId(match.id)}
                    className={`w-full text-left rounded-md border p-3.5 transition-colors ${
                      isSelected
                        ? 'border-emerald-600 bg-emerald-50/40 ring-1 ring-emerald-600/30'
                        : 'border-border bg-card hover:bg-muted/40'
                    }`}
                  >
                    <div className="flex items-start justify-between gap-3">
                      <div className="flex items-center gap-2 min-w-0">
                        <FileText className="h-4 w-4 text-primary flex-shrink-0" />
                        <span className="font-semibold text-sm text-foreground truncate">
                          {match.name}
                        </span>
                        <Badge
                          variant="outline"
                          className={`flex-shrink-0 text-[10px] px-1.5 py-0 ${
                            match.is_draft
                              ? 'border-blue-300 bg-blue-50 text-blue-800'
                              : 'border-emerald-300 bg-emerald-50 text-emerald-800'
                          }`}
                        >
                          {match.is_draft ? 'Draft' : 'Published'}
                        </Badge>
                      </div>
                      <Badge
                        variant="secondary"
                        className="flex-shrink-0 bg-amber-100 text-amber-900 border border-amber-200 font-semibold"
                      >
                        {percent}% similar
                      </Badge>
                    </div>

                    <div className="mt-1.5 flex flex-wrap items-center gap-3 text-xs text-muted-foreground">
                      <span>Source: {formatSourceLabel(match.source_type)}</span>
                      <span>•</span>
                      <span>{formatFileSize(match.content_size_bytes)}</span>
                      <span>•</span>
                      <span className="inline-flex items-center gap-1">
                        <Clock className="h-3 w-3" />
                        Updated {formatRelativeDate(match.updated_at)}
                      </span>
                    </div>

                    {match.matched_reasons.length > 0 && (
                      <div className="mt-2 flex flex-wrap gap-1.5">
                        {match.matched_reasons.map((reason, idx) => (
                          <span
                            key={idx}
                            className="inline-block rounded bg-muted px-2 py-0.5 text-xs text-muted-foreground"
                          >
                            {reason}
                          </span>
                        ))}
                      </div>
                    )}
                  </button>
                );
              })}
            </div>
          </div>

          {/* Optional side-by-side content comparison */}
          {showCompare && (
            <div className="grid grid-cols-1 md:grid-cols-2 gap-3 rounded-md border border-border bg-muted/20 p-3">
              <div className="space-y-1.5 min-w-0">
                <div className="text-xs font-semibold text-foreground truncate">
                  Existing: {selectedMatch.name}
                </div>
                <pre className="max-h-48 overflow-auto whitespace-pre-wrap rounded border border-border bg-background p-2.5 text-xs text-muted-foreground font-mono">
                  {selectedMatch.content}
                </pre>
              </div>
              <div className="space-y-1.5 min-w-0">
                <div className="text-xs font-semibold text-foreground truncate">
                  New Draft: {draftTitle}
                </div>
                <pre className="max-h-48 overflow-auto whitespace-pre-wrap rounded border border-border bg-background p-2.5 text-xs text-muted-foreground font-mono">
                  {draftContent}
                </pre>
              </div>
            </div>
          )}

          {/* Update mode selector */}
          <div className="rounded-md border border-border bg-muted/20 p-3.5 space-y-2.5">
            <Label className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
              How should "{selectedMatch.name}" be updated?
            </Label>
            <RadioGroup
              value={mergeMode}
              onValueChange={(val) => setMergeMode(val === 'replace' ? 'replace' : 'append')}
              className="grid grid-cols-1 sm:grid-cols-2 gap-2.5"
            >
              <label
                htmlFor="merge-mode-append"
                className={`flex items-start gap-2.5 rounded-md border p-2.5 cursor-pointer transition-colors ${
                  mergeMode === 'append' ? 'border-emerald-600 bg-background' : 'border-border bg-background/60'
                }`}
              >
                <RadioGroupItem value="append" id="merge-mode-append" className="mt-0.5" />
                <div className="space-y-0.5">
                  <div className="text-sm font-medium text-foreground">Append draft updates</div>
                  <div className="text-xs text-muted-foreground">
                    Preserves existing steps and appends your draft below a separator.
                  </div>
                </div>
              </label>

              <label
                htmlFor="merge-mode-replace"
                className={`flex items-start gap-2.5 rounded-md border p-2.5 cursor-pointer transition-colors ${
                  mergeMode === 'replace' ? 'border-emerald-600 bg-background' : 'border-border bg-background/60'
                }`}
              >
                <RadioGroupItem value="replace" id="merge-mode-replace" className="mt-0.5" />
                <div className="space-y-0.5">
                  <div className="text-sm font-medium text-foreground">Replace existing content</div>
                  <div className="text-xs text-muted-foreground">
                    Overwrites the existing runbook body with your new draft content.
                  </div>
                </div>
              </label>
            </RadioGroup>
          </div>
        </div>

        <DialogFooter className="gap-2 sm:justify-between border-t border-border pt-3">
          <Button
            type="button"
            variant="ghost"
            disabled={isBusy}
            onClick={() => onOpenChange(false)}
          >
            Back to Edit
          </Button>
          <div className="flex flex-wrap items-center gap-2 justify-end">
            <Button
              type="button"
              variant="outline"
              disabled={isBusy}
              onClick={onCreateNewAnyway}
              className="gap-1.5"
            >
              {isCreating ? (
                <Loader2 className="h-4 w-4 animate-spin" />
              ) : (
                <PlusCircle className="h-4 w-4" />
              )}
              {createLabel}
            </Button>
            <Button
              type="button"
              disabled={isBusy}
              onClick={() => onUpdateExisting(selectedMatch, mergeMode)}
              className="gap-1.5 active-range-bg text-white"
            >
              {isUpdating ? (
                <Loader2 className="h-4 w-4 animate-spin" />
              ) : (
                <GitMerge className="h-4 w-4" />
              )}
              {selectedMatch.is_draft ? 'Update Existing Draft' : 'Update Existing Runbook'}
            </Button>
          </div>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
