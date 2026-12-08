import { useState, useEffect } from 'react';
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from '../ui/dialog';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '../ui/tabs';
import { Upload, BookOpen, FilePenLine } from 'lucide-react';
import { UploadTab } from './UploadTab';
import { ConfluenceTab } from './ConfluenceTab';
import { CreateDraftTab } from './CreateDraftTab';
import { ErrorBoundary } from './ErrorBoundary';

export type AddRunbooksTab = 'draft' | 'upload' | 'confluence';

interface AddRunbooksDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  confluenceConfigured: boolean;
  defaultTab?: AddRunbooksTab;
}

export function AddRunbooksDialog({
  open,
  onOpenChange,
  confluenceConfigured,
  defaultTab = 'upload'
}: AddRunbooksDialogProps) {
  const [activeTab, setActiveTab] = useState<AddRunbooksTab>(defaultTab);

  useEffect(() => {
    if (open) {
      setActiveTab(defaultTab);
    }
  }, [open, defaultTab]);

  function handleTabChange(value: string) {
    if (value === 'draft' || value === 'upload' || value === 'confluence') {
      setActiveTab(value);
    }
  }

  function handleOpenChange(isOpen: boolean) {
    if (isOpen) {
      setActiveTab(defaultTab);
    }
    onOpenChange(isOpen);
  }

  function handleClose() {
    onOpenChange(false);
  }

  return (
    <Dialog open={open} onOpenChange={handleOpenChange}>
      <DialogContent className="sm:max-w-xl">
        <DialogHeader>
          <DialogTitle className="text-xl font-semibold">Add Runbooks</DialogTitle>
        </DialogHeader>

        <Tabs
          value={activeTab}
          onValueChange={handleTabChange}
          className="w-full flex flex-col flex-1"
        >
          <TabsList className="w-full">
            <TabsTrigger value="draft" className="flex-1">
              <FilePenLine className="h-4 w-4 mr-2" />
              New Draft
            </TabsTrigger>
            <TabsTrigger value="upload" className="flex-1">
              <Upload className="h-4 w-4 mr-2" />
              Upload Files
            </TabsTrigger>
            <TabsTrigger value="confluence" className="flex-1">
              <BookOpen className="h-4 w-4 mr-2" />
              Confluence
            </TabsTrigger>
          </TabsList>

          <TabsContent value="draft" className="mt-4 flex-1">
            <ErrorBoundary>
              <CreateDraftTab onClose={handleClose} />
            </ErrorBoundary>
          </TabsContent>

          <TabsContent value="upload" className="mt-4 flex-1">
            <ErrorBoundary>
              <UploadTab onClose={handleClose} />
            </ErrorBoundary>
          </TabsContent>

          <TabsContent value="confluence" className="mt-4 flex-1">
            <ErrorBoundary>
              <ConfluenceTab
                confluenceConfigured={confluenceConfigured}
                onClose={handleClose}
              />
            </ErrorBoundary>
          </TabsContent>
        </Tabs>
      </DialogContent>
    </Dialog>
  );
}
