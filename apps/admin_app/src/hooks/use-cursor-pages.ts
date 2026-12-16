import * as React from "react";

import type { Page } from "@/lib/admin-types";

import { useAdminQuery } from "./use-admin-api";

/**
 * Cursor-follow paging over a server-paginated admin list: page 1 loads,
 * "Load more" appends the next cursor page. Refetches after cache invalidation
 * update stored pages in place instead of staying stale.
 */
export function useCursorPages<T>(basePath: string) {
  const [cursor, setCursor] = React.useState("");
  const [rows, setRows] = React.useState<T[]>([]);
  const path = cursor
    ? `${basePath}${basePath.includes("?") ? "&" : "?"}cursor=${encodeURIComponent(cursor)}`
    : basePath;
  const query = useAdminQuery<Page<T>>(path);
  const pagesRef = React.useRef<Map<string, T[]>>(new Map());
  const lastSyncRef = React.useRef("");

  // New filter set → drop accumulated rows and restart from page 1.
  React.useEffect(() => {
    void basePath;
    setCursor("");
    setRows([]);
    pagesRef.current.clear();
    lastSyncRef.current = "";
  }, [basePath]);

  React.useEffect(() => {
    if (!query.data) return;
    const syncKey = `${basePath}|${cursor}|${query.dataUpdatedAt}`;
    if (lastSyncRef.current === syncKey) return;
    lastSyncRef.current = syncKey;

    if (cursor === "") {
      pagesRef.current.clear();
    }
    pagesRef.current.set(cursor, query.data.data ?? []);
    const merged: T[] = [];
    for (const page of pagesRef.current.values()) {
      merged.push(...page);
    }
    setRows(merged);
  }, [query.data, query.dataUpdatedAt, basePath, cursor]);

  return {
    rows,
    nextCursor: query.data?.next_cursor ?? "",
    isLoading: query.isLoading,
    isFetching: query.isFetching,
    isError: query.isError,
    error: query.error,
    refetch: query.refetch,
    loadMore: () => {
      const next = query.data?.next_cursor ?? "";
      if (next) setCursor(next);
    },
  };
}
