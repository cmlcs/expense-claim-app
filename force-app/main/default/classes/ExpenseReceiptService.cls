/**
 * Manages receipt uploads associated with Expense Claim items.
 *
 * System-level file access supports both authenticated and verified
 * guest submissions. Receipt correlation keys are consumed after linking.
 */
public without sharing class ExpenseReceiptService {
  /** Exception raised when receipt processing cannot be completed. */
  public class ExpenseReceiptException extends Exception {
  }

  /** Holds state used while linking uploaded receipts. */
  private class ReceiptLinkContext {
    private Map<String, Id> itemIdByUploadKey;
    private List<ContentDocumentLink> links;
    private List<ContentVersion> consumedVersions;

    /**
     * Creates receipt-linking state.
     *
     * @param itemIdByUploadKey Expense Item IDs keyed by upload key.
     */
    private ReceiptLinkContext(Map<String, Id> itemIdByUploadKey) {
      this.itemIdByUploadKey = itemIdByUploadKey;
      this.links = new List<ContentDocumentLink>();
      this.consumedVersions = new List<ContentVersion>();
    }
  }

  /**
   * Creates an opaque receipt upload key.
   *
   * @return Cryptographically random 64-character hexadecimal key.
   */
  public static String createUploadKey() {
    return EncodingUtil.convertToHex(Crypto.generateAesKey(256));
  }

  /**
   * Validates receipt requirements for authenticated claimants.
   *
   * @param requestItems Claimant-supplied expense item DTOs.
   * @param preparedItems Expense items after policy application.
   */
  public static void validateReceipts(
    List<ExpenseItemDto> requestItems,
    List<Expense_Item__c> preparedItems
  ) {
    ExpenseReceiptValidator.validate(requestItems, preparedItems);
  }

  /**
   * Resolves receipts by correlation key and links them to saved items
   * for authenticated submissions.
   *
   * @param requestItems DTOs containing receipt upload keys.
   * @param insertedItems Saved expense items in matching list order.
   */
  public static void linkReceipts(
    List<ExpenseItemDto> requestItems,
    List<Expense_Item__c> insertedItems
  ) {
    ExpenseReceiptValidator.validateForLinking(requestItems, insertedItems);

    Map<String, Id> itemIdByUploadKey = buildItemIdByUploadKey(
      requestItems,
      insertedItems
    );

    if (itemIdByUploadKey.isEmpty()) {
      return;
    }

    List<ContentVersion> receiptVersions = findReceiptVersions(
      itemIdByUploadKey.keySet()
    );

    if (receiptVersions.isEmpty()) {
      return;
    }

    linkAndConsumeReceipts(receiptVersions, itemIdByUploadKey);
  }

  /**
   * Links receipt versions already verified by the internal guest resolver.
   *
   * This method must only receive server-verified ContentVersion records.
   *
   * @param requestItems Claimant-supplied Expense Item DTOs.
   * @param insertedItems Saved expense items in matching list order.
   * @param verifiedVersions Server-verified receipt versions.
   */
  public static void linkGuestReceipts(
    List<ExpenseItemDto> requestItems,
    List<Expense_Item__c> insertedItems,
    List<ContentVersion> verifiedVersions
  ) {
    ExpenseReceiptValidator.validateForLinking(requestItems, insertedItems);

    if (verifiedVersions.isEmpty()) {
      return;
    }

    Map<String, Id> itemIdByUploadKey = buildItemIdByUploadKey(
      requestItems,
      insertedItems
    );

    linkAndConsumeReceipts(verifiedVersions, itemIdByUploadKey);
  }

  private static Map<String, Id> buildItemIdByUploadKey(
    List<ExpenseItemDto> requestItems,
    List<Expense_Item__c> insertedItems
  ) {
    Map<String, Id> itemIdByUploadKey = new Map<String, Id>();

    for (Integer index = 0; index < requestItems.size(); index++) {
      String uploadKey = normalizeUploadKey(
        requestItems[index].receiptUploadKey
      );

      if (String.isBlank(uploadKey)) {
        continue;
      }

      Id expenseItemId = insertedItems[index].Id;

      if (expenseItemId == null) {
        throw new ExpenseReceiptException(
          'Receipt files cannot be linked before the expense item is saved.'
        );
      }

      if (itemIdByUploadKey.containsKey(uploadKey)) {
        throw new ExpenseReceiptException(
          'A receipt upload key cannot be reused across expense lines.'
        );
      }

      itemIdByUploadKey.put(uploadKey, expenseItemId);
    }

    return itemIdByUploadKey;
  }

  private static List<ContentVersion> findReceiptVersions(
    Set<String> uploadKeys
  ) {
    return [
      SELECT Id, ContentDocumentId, Expense_Receipt_Key_fileupload__c
      FROM ContentVersion
      WHERE IsLatest = TRUE AND Expense_Receipt_Key_fileupload__c IN :uploadKeys
      WITH SYSTEM_MODE
    ];
  }

  private static void linkAndConsumeReceipts(
    List<ContentVersion> receiptVersions,
    Map<String, Id> itemIdByUploadKey
  ) {
    ReceiptLinkContext context = new ReceiptLinkContext(itemIdByUploadKey);

    for (ContentVersion version : receiptVersions) {
      addReceiptLink(version, context);
    }

    persistReceiptLinks(context.links);
    consumeReceiptKeys(context.consumedVersions);
  }

  private static void addReceiptLink(
    ContentVersion version,
    ReceiptLinkContext context
  ) {
    String uploadKey = normalizeUploadKey(
      version.Expense_Receipt_Key_fileupload__c
    );

    Id expenseItemId = context.itemIdByUploadKey.get(uploadKey);

    if (expenseItemId == null) {
      return;
    }

    context.links.add(
      new ContentDocumentLink(
        ContentDocumentId = version.ContentDocumentId,
        LinkedEntityId = expenseItemId,
        ShareType = 'V',
        Visibility = 'AllUsers'
      )
    );

    context.consumedVersions.add(
      new ContentVersion(
        Id = version.Id,
        Expense_Receipt_Key_fileupload__c = null
      )
    );
  }

  private static void persistReceiptLinks(List<ContentDocumentLink> links) {
    if (links.isEmpty()) {
      return;
    }

    Database.insert(links, true, AccessLevel.SYSTEM_MODE);
  }

  private static void consumeReceiptKeys(
    List<ContentVersion> consumedVersions
  ) {
    if (consumedVersions.isEmpty()) {
      return;
    }

    Database.update(consumedVersions, true, AccessLevel.SYSTEM_MODE);
  }

  private static String normalizeUploadKey(String uploadKey) {
    if (String.isBlank(uploadKey)) {
      return null;
    }

    return uploadKey.trim();
  }
}
