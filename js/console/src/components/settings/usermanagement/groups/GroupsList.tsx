import { Button, Table } from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import { useThrottle } from 'components/hooks/useThrottle'
import {
  PageToolbarPortal,
  ToolbarSearchInput,
} from 'components/layout/PageToolbar'
import { GqlError } from 'components/utils/Alert'
import { useFetchPaginatedData } from 'components/utils/table/useFetchPaginatedData'
import { GroupsDocument } from 'generated/graphql-documents'
import { useMemo, useState } from 'react'
import { mapExistingNodes } from 'utils/graphql'
import {
  membershipExpandTableProps,
  useMembershipListPagination,
} from '../MembershipExpandPanel'
import { ListWrapperSC } from '../users/UsersList'
import { GROUP_CREATE_ID_KEY, GroupEditT } from './Groups'
import { GroupMembersExpand, groupsCols } from './GroupsColumns'

export type GroupsListMeta = {
  editable: boolean
  setGroupEdit: (group: Nullable<GroupEditT>) => void
}

export function GroupsList({
  setGroupEdit,
}: {
  setGroupEdit: (group: Nullable<GroupEditT>) => void
}) {
  const { me } = useLogin()
  const [q, setQ] = useState('')
  const throttledQ = useThrottle(q, 300)

  const { data, loading, error, pageInfo, fetchNextPage, setVirtualSlice } =
    useFetchPaginatedData(
      { query: GroupsDocument, keyPath: ['groups'], pageSize: 20 },
      { q: throttledQ }
    )
  const groups = useMemo(() => mapExistingNodes(data?.groups), [data?.groups])
  const onVirtualSliceChange = useMembershipListPagination({
    itemCount: groups.length,
    hasNextPage: pageInfo?.hasNextPage,
    isFetching: loading,
    fetchNextPage,
    setVirtualSlice,
  })

  const meta: GroupsListMeta = useMemo(
    () => ({
      editable: !!me?.roles?.admin,
      setGroupEdit,
    }),
    [me?.roles?.admin, setGroupEdit]
  )

  return (
    <ListWrapperSC>
      <PageToolbarPortal>
        <ToolbarSearchInput
          placeholder="Search groups"
          value={q}
          onChange={setQ}
        />
      </PageToolbarPortal>
      {error ? (
        <GqlError error={error} />
      ) : (
        <Table
          fullHeightWrap
          virtualizeRows
          {...membershipExpandTableProps}
          // temporary credential groups never have members, so there's nothing to expand
          getRowCanExpand={(row) => !row.original.jit}
          onRowClick={(_e, row) => {
            if (row.getCanExpand()) row.getToggleExpandedHandler()()
          }}
          data={groups}
          loading={!data && loading}
          columns={groupsCols}
          reactTableOptions={{ meta }}
          onVirtualSliceChange={onVirtualSliceChange}
          renderExpanded={({ row }) => (
            <GroupMembersExpand
              row={row}
              editable={meta.editable}
              setGroupEdit={setGroupEdit}
            />
          )}
          emptyStateProps={{
            ...(!throttledQ
              ? {
                  message: "Looks like you don't have any groups yet.",
                  children: (
                    <Button
                      floating
                      onClick={() => setGroupEdit(GROUP_CREATE_ID_KEY)}
                    >
                      Create group
                    </Button>
                  ),
                }
              : { message: `No groups found for ${throttledQ}` }),
          }}
        />
      )}
    </ListWrapperSC>
  )
}
