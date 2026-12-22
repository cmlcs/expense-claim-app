/**
 * Submits Expense Claims for verified unauthenticated claimants.
 *
 * The browser supplies claimant-controlled values only.
 * Identity, policy fields and lifecycle values are prepared server-side.
 */
public without sharing class ExpenseClaimGuestSubmissionService {
  private static final String STATUS_DRAFT = 'Draft';

  /**
   * Submits a claim for the Contact bound to a verified access session.
   *
   * Rollback restores the access session if any submission step fails.
   *
   * @param accessToken Verified guest access token.
   * @param request Claimant-supplied Expense Claim request.
   * @return Submitted Expense Claim response.
   */
  public static ExpenseClaimResponseDto submitClaim(
    String accessToken,
    ExpenseClaimRequestDto request
  ) {
    requireRequest(request);

    ExpenseClaimGuestAccessService.AccessContext accessContext = ExpenseClaimGuestAccessService.validateAccessToken(
      accessToken
    );

    Contact claimantContact = findClaimantContact(accessContext.contactId);

    Savepoint submissionSavepoint = Database.setSavepoint();

    try {
      return submitClaimTransactional(accessContext, claimantContact, request);
    } catch (Exception exceptionValue) {
      Database.rollback(submissionSavepoint);
      throw exceptionValue;
    }
  }

  /**
   * Performs the state-changing portion of a verified guest submission.
   *
   * The access session is consumed first to prevent concurrent reuse.
   *
   * @param accessContext Validated guest access context.
   * @param claimantContact Verified claimant Contact.
   * @param request Claimant-supplied submission request.
   * @return Submitted Expense Claim response.
   */
  private static ExpenseClaimResponseDto submitClaimTransactional(
    ExpenseClaimGuestAccessService.AccessContext accessContext,
    Contact claimantContact,
    ExpenseClaimRequestDto request
  ) {
    ExpenseClaimGuestAccessService.markUsed(accessContext.accessId);

    Expense_Claim__c claim = createGuestClaim(request);

    List<Expense_Item__c> items = createGuestItems(request.items);

    ExpenseClaimService.prepareForGuestSubmission(
      claim,
      items,
      claimantContact
    );

    List<ContentVersion> verifiedReceipts = ExpenseGuestReceiptResolver.resolve(
      request.items,
      items
    );

    ExpenseClaimPersistenceService.persistGuestSubmission(claim, items);

    ExpenseReceiptService.linkGuestReceipts(
      request.items,
      items,
      verifiedReceipts
    );

    return ExpenseClaimDtoMapper.toResponse(claim, items);
  }

  /**
   * Requires a valid submission request with expense items.
   *
   * @param request Claimant-supplied submission request.
   */
  private static void requireRequest(ExpenseClaimRequestDto request) {
    if (request == null) {
      throw new ExpenseClaimService.ExpenseClaimException(
        'Expense claim request is required.'
      );
    }

    if (request.items == null || request.items.isEmpty()) {
      throw new ExpenseClaimService.ExpenseClaimException(
        'At least one Expense Item is required.'
      );
    }
  }

  /**
   * Loads the Contact already bound to the verified guest session.
   *
   * @param contactId Verified Contact ID from the access context.
   * @return Verified claimant Contact.
   */
  private static Contact findClaimantContact(Id contactId) {
    if (contactId == null) {
      throw missingClaimantException();
    }

    List<Contact> contacts = [
      SELECT Id, Name, Email
      FROM Contact
      WHERE Id = :contactId AND Email != NULL
      WITH SYSTEM_MODE
      LIMIT 1
    ];

    if (contacts.isEmpty()) {
      throw missingClaimantException();
    }

    return contacts[0];
  }

  /**
   * Creates a claim containing only permitted claimant input fields.
   *
   * @param request Claimant-supplied request.
   * @return Allowlisted Draft Expense Claim.
   */
  private static Expense_Claim__c createGuestClaim(
    ExpenseClaimRequestDto request
  ) {
    Expense_Claim__c mappedClaim = ExpenseClaimDtoMapper.toExpenseClaim(
      request
    );

    return new Expense_Claim__c(
      Status__c = STATUS_DRAFT,
      Description__c = mappedClaim.Description__c,
      External_Reference__c = mappedClaim.External_Reference__c
    );
  }

  /**
   * Creates items containing only permitted claimant input fields.
   *
   * @param requestItems Claimant-supplied expense item DTOs.
   * @return Allowlisted Expense Items.
   */
  private static List<Expense_Item__c> createGuestItems(
    List<ExpenseItemDto> requestItems
  ) {
    List<Expense_Item__c> mappedItems = ExpenseClaimDtoMapper.toExpenseItems(
      requestItems
    );

    List<Expense_Item__c> guestItems = new List<Expense_Item__c>();

    for (Expense_Item__c mappedItem : mappedItems) {
      guestItems.add(createGuestItem(mappedItem));
    }

    return guestItems;
  }

  /**
   * Creates one Expense Item without server-controlled fields.
   *
   * @param mappedItem Expense Item produced by the DTO mapper.
   * @return Allowlisted Expense Item.
   */
  private static Expense_Item__c createGuestItem(Expense_Item__c mappedItem) {
    if (mappedItem == null) {
      return null;
    }

    return new Expense_Item__c(
      Expense_Date__c = mappedItem.Expense_Date__c,
      Description__c = mappedItem.Description__c,
      Expense_Type_Code__c = mappedItem.Expense_Type_Code__c,
      Claimed_Amount__c = mappedItem.Claimed_Amount__c,
      Distance__c = mappedItem.Distance__c,
      Business_Purpose__c = mappedItem.Business_Purpose__c
    );
  }

  /**
   * Creates the missing verified claimant exception.
   *
   * @return Expense Claim domain exception.
   */
  private static ExpenseClaimService.ExpenseClaimException missingClaimantException() {
    return new ExpenseClaimService.ExpenseClaimException(
      'A verified claimant Contact is required.'
    );
  }
}
