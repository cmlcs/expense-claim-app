/**
 * Tests ID-based receipt resolution and rejected guest receipt references.
 */
@IsTest
private class ExpenseGuestReceiptResolverTest {
  private static final String KEY_A = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  private static final String KEY_B = 'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789';

  private static final String INVALID_RECEIPT_MESSAGE = 'One or more uploaded receipts could not be verified. Please upload the receipts again.';

  @IsTest
  static void resolvesReceiptsAcrossExpenseItems() {
    User uploader = createUploader();

    System.runAs(uploader) {
      Id firstId = createReceipt('First receipt', KEY_A);

      Id secondId = createReceipt('Second receipt', KEY_A);

      Id thirdId = createReceipt('Third receipt', KEY_B);

      List<ExpenseItemDto> requestItems = new List<ExpenseItemDto>{
        requestItem(KEY_A, new List<Id>{ firstId, secondId }),
        requestItem(KEY_B, new List<Id>{ thirdId })
      };

      List<Expense_Item__c> preparedItems = new List<Expense_Item__c>{
        requiredExpense(),
        requiredExpense()
      };

      Test.startTest();

      List<ContentVersion> resolved = ExpenseGuestReceiptResolver.resolve(
        requestItems,
        preparedItems
      );

      Test.stopTest();

      Map<Id, ContentVersion> resolvedById = new Map<Id, ContentVersion>(
        resolved
      );

      Assert.areEqual(
        new Set<Id>{ firstId, secondId, thirdId },
        resolvedById.keySet(),
        'Every uploaded receipt must be resolved.'
      );

      Assert.areEqual(
        KEY_A,
        resolvedById.get(firstId).Expense_Receipt_Key_fileupload__c,
        'The first expense must retain its exact upload key.'
      );

      Assert.areEqual(
        KEY_B,
        resolvedById.get(thirdId).Expense_Receipt_Key_fileupload__c,
        'The second expense must retain its own upload key.'
      );
    }
  }

  @IsTest
  static void permitsOptionalExpenseWithoutReceipt() {
    User uploader = createUploader();

    System.runAs(uploader) {
      Test.startTest();

      List<ContentVersion> resolved = ExpenseGuestReceiptResolver.resolve(
        new List<ExpenseItemDto>{ requestItem(KEY_A, new List<Id>()) },
        new List<Expense_Item__c>{ optionalExpense() }
      );

      Test.stopTest();

      Assert.areEqual(
        0,
        resolved.size(),
        'Optional expenses may be submitted without receipts.'
      );
    }
  }

  @IsTest
  static void rejectsMissingMandatoryReceipt() {
    User uploader = createUploader();

    System.runAs(uploader) {
      String actualMessage = resolveFailureMessage(
        new List<ExpenseItemDto>{ requestItem(KEY_A, new List<Id>()) },
        new List<Expense_Item__c>{ requiredExpense() }
      );

      Assert.areEqual(
        'A receipt is required for expense 1.',
        actualMessage,
        'A mandatory receipt must be provided.'
      );
    }
  }

  @IsTest
  static void rejectsReceiptWithDifferentKey() {
    User uploader = createUploader();

    System.runAs(uploader) {
      Id versionId = createReceipt('Wrong key receipt', KEY_A);

      String actualMessage = resolveFailureMessage(
        new List<ExpenseItemDto>{
          requestItem(KEY_B, new List<Id>{ versionId })
        },
        new List<Expense_Item__c>{ optionalExpense() }
      );

      Assert.areEqual(
        INVALID_RECEIPT_MESSAGE,
        actualMessage,
        'The receipt key must match the stored key.'
      );
    }
  }

  @IsTest
  static void rejectsDuplicateReceiptAcrossItems() {
    User uploader = createUploader();

    System.runAs(uploader) {
      Id versionId = createReceipt('Duplicate receipt', KEY_A);

      String actualMessage = resolveFailureMessage(
        new List<ExpenseItemDto>{
          requestItem(KEY_A, new List<Id>{ versionId }),
          requestItem(KEY_B, new List<Id>{ versionId })
        },
        new List<Expense_Item__c>{ optionalExpense(), optionalExpense() }
      );

      Assert.areEqual(
        INVALID_RECEIPT_MESSAGE,
        actualMessage,
        'A receipt cannot be reused across expense items.'
      );
    }
  }

  @IsTest
  static void rejectsReusedKeyAcrossItems() {
    User uploader = createUploader();

    System.runAs(uploader) {
      String actualMessage = resolveFailureMessage(
        new List<ExpenseItemDto>{
          requestItem(KEY_A, new List<Id>()),
          requestItem(KEY_A, new List<Id>())
        },
        new List<Expense_Item__c>{ optionalExpense(), optionalExpense() }
      );

      Assert.areEqual(
        'A receipt upload key cannot be reused across expense lines.',
        actualMessage,
        'Each expense item must have its own upload key.'
      );
    }
  }

  @IsTest
  static void rejectsNonContentVersionId() {
    User uploader = createUploader();

    System.runAs(uploader) {
      String actualMessage = resolveFailureMessage(
        new List<ExpenseItemDto>{
          requestItem(KEY_A, new List<Id>{ UserInfo.getUserId() })
        },
        new List<Expense_Item__c>{ optionalExpense() }
      );

      Assert.areEqual(
        INVALID_RECEIPT_MESSAGE,
        actualMessage,
        'Only ContentVersion IDs are accepted.'
      );
    }
  }

  @IsTest
  static void rejectsNullReceiptId() {
    User uploader = createUploader();

    System.runAs(uploader) {
      String actualMessage = resolveFailureMessage(
        new List<ExpenseItemDto>{ requestItem(KEY_A, new List<Id>{ null }) },
        new List<Expense_Item__c>{ optionalExpense() }
      );

      Assert.areEqual(
        INVALID_RECEIPT_MESSAGE,
        actualMessage,
        'Null receipt identifiers must be rejected.'
      );
    }
  }

  @IsTest
  static void rejectsConsumedReceiptKey() {
    User uploader = createUploader();

    System.runAs(uploader) {
      Id versionId = createReceipt('Consumed receipt', null);

      String actualMessage = resolveFailureMessage(
        new List<ExpenseItemDto>{
          requestItem(KEY_A, new List<Id>{ versionId })
        },
        new List<Expense_Item__c>{ requiredExpense() }
      );

      Assert.areEqual(
        INVALID_RECEIPT_MESSAGE,
        actualMessage,
        'A consumed receipt must not be accepted again.'
      );
    }
  }

  @IsTest
  static void rejectsReceiptUploadedByAnotherUser() {
    User uploader = createUploader();
    User otherUser = createUploader();

    Id versionId;

    System.runAs(uploader) {
      versionId = createReceipt('Another user receipt', KEY_A);
    }

    System.runAs(otherUser) {
      String actualMessage = resolveFailureMessage(
        new List<ExpenseItemDto>{
          requestItem(KEY_A, new List<Id>{ versionId })
        },
        new List<Expense_Item__c>{ optionalExpense() }
      );

      Assert.areEqual(
        INVALID_RECEIPT_MESSAGE,
        actualMessage,
        'Receipts uploaded by another user must be rejected.'
      );
    }
  }

  /**
   * Creates a distinct user for receipt ownership tests.
   *
   * @return Inserted test user.
   */
  private static User createUploader() {
    String uniqueValue = EncodingUtil.convertToHex(Crypto.generateAesKey(128));

    String emailAddress = 'receipt-' + uniqueValue + '@example.com';

    User uploader = new User(
      Username = emailAddress,
      Email = emailAddress,
      LastName = 'Receipt Resolver Test',
      Alias = 'rcpttest',
      ProfileId = UserInfo.getProfileId(),
      TimeZoneSidKey = 'America/Los_Angeles',
      LocaleSidKey = 'en_US',
      EmailEncodingKey = 'UTF-8',
      LanguageLocaleKey = 'en_US'
    );

    Database.insert(uploader, true, AccessLevel.SYSTEM_MODE);

    return uploader;
  }

  /**
   * Creates an Expense Item with a mandatory receipt policy.
   *
   * @return Prepared Expense Item.
   */
  private static Expense_Item__c requiredExpense() {
    return new Expense_Item__c(Receipt_Required__c = true);
  }

  /**
   * Creates an Expense Item with an optional receipt policy.
   *
   * @return Prepared Expense Item.
   */
  private static Expense_Item__c optionalExpense() {
    return new Expense_Item__c(Receipt_Required__c = false);
  }

  /**
   * Creates an expense item request containing receipt references.
   *
   * @param uploadKey Receipt correlation key.
   * @param versionIds Uploaded ContentVersion IDs.
   * @return Expense Item request DTO.
   */
  private static ExpenseItemDto requestItem(
    String uploadKey,
    List<Id> versionIds
  ) {
    ExpenseItemDto item = new ExpenseItemDto();

    item.receiptUploadKey = uploadKey;

    item.receiptContentVersionIds = versionIds;

    return item;
  }

  /**
   * Creates a receipt uploaded by the running user.
   *
   * @param title Receipt title.
   * @param uploadKey Receipt correlation key.
   * @return Inserted ContentVersion ID.
   */
  private static Id createReceipt(String title, String uploadKey) {
    ContentVersion version = new ContentVersion(
      Title = title,
      PathOnClient = title + '.txt',
      VersionData = Blob.valueOf('Test receipt'),
      Expense_Receipt_Key_fileupload__c = uploadKey
    );

    Database.insert(version, true, AccessLevel.SYSTEM_MODE);

    return version.Id;
  }

  /**
   * Executes receipt resolution and captures the domain exception.
   *
   * Returns null if the resolver does not reject the request,
   * causing the assertion in the calling test to fail.
   *
   * @param requestItems Claimant-supplied expense items.
   * @param preparedItems Expense items after policy application.
   * @return Exception message, or null if resolution succeeds.
   */
  private static String resolveFailureMessage(
    List<ExpenseItemDto> requestItems,
    List<Expense_Item__c> preparedItems
  ) {
    String failureMessage;

    Test.startTest();

    try {
      ExpenseGuestReceiptResolver.resolve(requestItems, preparedItems);
    } catch (ExpenseReceiptService.ExpenseReceiptException exceptionValue) {
      failureMessage = exceptionValue.getMessage();
    }

    Test.stopTest();

    return failureMessage;
  }
}
