/**
 * Resolves uploaded receipts for verified guest submissions.
 *
 * Explicit ContentVersion IDs are required for the guest lookup.
 * Client identifiers are verified against their receipt keys and uploader.
 */
public inherited sharing class ExpenseGuestReceiptResolver {
  /**
   * Resolves and verifies every supplied receipt before persistence.
   *
   * @param requestItems Claimant-supplied expense items.
   * @param preparedItems Expense items after server-side policy.
   * @return Verified ContentVersion records.
   */
  public static List<ContentVersion> resolve(
    List<ExpenseItemDto> requestItems,
    List<Expense_Item__c> preparedItems
  ) {
    ExpenseReceiptValidator.validateForLinking(requestItems, preparedItems);

    Map<Id, String> expectedKeys = collectExpectedKeys(requestItems);

    List<ContentVersion> versions = findReceiptVersions(expectedKeys.keySet());

    Set<String> existingKeys = validateResolvedVersions(versions, expectedKeys);

    ExpenseReceiptValidator.validateResolvedReceipts(
      requestItems,
      preparedItems,
      existingKeys
    );

    return versions;
  }

  private static Map<Id, String> collectExpectedKeys(
    List<ExpenseItemDto> requestItems
  ) {
    Map<Id, String> expectedKeys = new Map<Id, String>();
    Set<String> usedUploadKeys = new Set<String>();

    for (ExpenseItemDto requestItem : requestItems) {
      String uploadKey = String.isBlank(requestItem.receiptUploadKey)
        ? null
        : requestItem.receiptUploadKey.trim();

      if (uploadKey != null && !usedUploadKeys.add(uploadKey)) {
        throw new ExpenseReceiptService.ExpenseReceiptException(
          'A receipt upload key cannot be reused across expense lines.'
        );
      }

      addExpectedVersions(requestItem, uploadKey, expectedKeys);
    }

    return expectedKeys;
  }

  private static void addExpectedVersions(
    ExpenseItemDto requestItem,
    String uploadKey,
    Map<Id, String> expectedKeys
  ) {
    if (requestItem.receiptContentVersionIds == null) {
      return;
    }

    for (Id versionId : requestItem.receiptContentVersionIds) {
      validateVersionReference(versionId, uploadKey, expectedKeys);

      expectedKeys.put(versionId, uploadKey);
    }
  }

  private static void validateVersionReference(
    Id versionId,
    String uploadKey,
    Map<Id, String> expectedKeys
  ) {
    if (
      String.isBlank(uploadKey) ||
      versionId == null ||
      versionId.getSObjectType() != ContentVersion.SObjectType ||
      expectedKeys.containsKey(versionId)
    ) {
      throw invalidReceiptException();
    }
  }

  private static List<ContentVersion> findReceiptVersions(Set<Id> versionIds) {
    if (versionIds.isEmpty()) {
      return new List<ContentVersion>();
    }

    Id uploaderId = UserInfo.getUserId();

    return [
      SELECT Id, ContentDocumentId, Expense_Receipt_Key_fileupload__c
      FROM ContentVersion
      WHERE Id IN :versionIds AND IsLatest = TRUE AND CreatedById = :uploaderId
      WITH SYSTEM_MODE
    ];
  }

  private static Set<String> validateResolvedVersions(
    List<ContentVersion> versions,
    Map<Id, String> expectedKeys
  ) {
    if (versions.size() != expectedKeys.size()) {
      throw invalidReceiptException();
    }

    Set<String> existingKeys = new Set<String>();

    for (ContentVersion version : versions) {
      String expectedKey = expectedKeys.get(version.Id);

      if (
        expectedKey == null ||
        !expectedKey.equals(version.Expense_Receipt_Key_fileupload__c) ||
        version.ContentDocumentId == null
      ) {
        throw invalidReceiptException();
      }

      existingKeys.add(expectedKey);
    }

    return existingKeys;
  }

  private static ExpenseReceiptService.ExpenseReceiptException invalidReceiptException() {
    return new ExpenseReceiptService.ExpenseReceiptException(
      'One or more uploaded receipts could not be verified. Please upload the receipts again.'
    );
  }
}
