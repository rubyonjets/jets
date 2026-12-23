module Jets::Rule
  class Base
    def self.inherited(*)
      raise Jets::Error, "Jets 7 cannot deploy AWS Config rules. Keep the rule on its original stack."
    end
  end
end
