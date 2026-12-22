/**
 * Handles email delivery for guest Expense Claim verification.
 *
 * Resolves the organization-specific sender and sends verification
 * codes without exposing email infrastructure to the Guest User.
 */
public inherited sharing class ExpenseClaimVerificationEmailService {
  /**
   * Sends a verification code to the matched Contact.
   *
   * @param email Recipient email address.
   * @param verificationCode Clear-text verification code.
   * @param expiryMinutes Verification code validity in minutes.
   */
  public static void sendVerificationEmail(
    String email,
    String verificationCode,
    Integer expiryMinutes
  ) {
    Messaging.SingleEmailMessage message = new Messaging.SingleEmailMessage();

    Id senderId = resolveVerificationEmailSender();

    if (senderId != null) {
      message.setOrgWideEmailAddressId(senderId);
    }

    message.setToAddresses(new List<String>{ email });

    message.setSubject('Your Expense Claim verification code');

    message.setPlainTextBody(
      'Your Expense Claim verification code is ' +
        verificationCode +
        '.\n\n' +
        'This code expires in ' +
        String.valueOf(expiryMinutes) +
        ' minutes.\n\n' +
        'If you did not request this code, you can ignore this email.'
    );

    Messaging.SendEmailResult[] results = Messaging.sendEmail(
      new List<Messaging.SingleEmailMessage>{ message },
      false
    );

    if (results.isEmpty() || !results[0].isSuccess()) {
      throw new ExpenseClaimGuestAccessService.GuestAccessException(
        'Unable to send the verification email.'
      );
    }
  }

  /**
   * Resolves the configured Organization-Wide Email Address.
   *
   * Guest users require an explicitly configured sender.
   * Authenticated execution may use the default sender.
   *
   * @return Organization-Wide Email Address record ID.
   */
  private static Id resolveVerificationEmailSender() {
    Expense_Settings__mdt settings = ExpensePolicyService.getSettings();

    String senderAddress = settings.Verification_Email_Sender__c;

    if (String.isBlank(senderAddress)) {
      if (UserInfo.getUserType() == 'Guest') {
        throw new ExpenseClaimGuestAccessService.GuestAccessException(
          'The verification email sender is not configured.'
        );
      }

      return null;
    }

    senderAddress = senderAddress.trim();

    List<OrgWideEmailAddress> senders = [
      SELECT Id
      FROM OrgWideEmailAddress
      WHERE Address = :senderAddress
      WITH SYSTEM_MODE
      LIMIT 2
    ];

    if (senders.size() != 1) {
      throw new ExpenseClaimGuestAccessService.GuestAccessException(
        'The configured verification email sender is unavailable.'
      );
    }

    return senders[0].Id;
  }
}
